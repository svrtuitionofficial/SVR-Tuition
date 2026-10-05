/// Owner approval workflow (20261006_admin_control.sql + /api/admin/approvals). Staff (sub-admins, tutors) whose
/// action needs the owner's OK file a request instead of doing it; the owner approves it in Admin › Approvals and
/// the server performs the action. The owner (full admin) never needs approval.
///
/// Hook points for the lead (call [approvalGate] first, run the action only when it returns true):
///  * payments waive (record_payment_sheet.dart `waiveMonth`):
///      type: feeWaiver, amountPaise: the month's fee, payload: {student_id, student_name, month, year, reason}
///  * refund (record_payment_sheet.dart status → 'refunded'):
///      type: refund, amountPaise: payment.amount, payload: {payment_id, student_name, reason}
///  * discount: on one pending fee entry → payload {payment_id, discount (paise), student_name}; or a standing monthly
///    discount (fee override, 20261006_fee_automation.sql) → payload {student_id, student_name, discount_type: percent|flat,
///    discount_value (whole % or paise), valid_from: 'YYYY-MM-01', valid_to?: 'YYYY-MM-01', label?}
///  * delete student (user_manager.dart delete): type: deleteStudent, payload: {student_id, student_name}
///  * tutor salary payment is already wired in Admin › Payroll (type: payrollPayment).
library;

import 'package:flutter/material.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../core/api.dart';
import '../core/supabase.dart';
import '../theme/theme.dart';
import '../ui/ui.dart';
import 'date_utils.dart' show formatRupees, monthNames;

enum ApprovalType { refund, discount, feeWaiver, deleteStudent, payrollPayment, other }

const approvalTypeKeys = {
  ApprovalType.refund: 'refund',
  ApprovalType.discount: 'discount',
  ApprovalType.feeWaiver: 'fee_waiver',
  ApprovalType.deleteStudent: 'delete_student',
  ApprovalType.payrollPayment: 'payroll_payment',
  ApprovalType.other: 'other',
};

const approvalTypeLabels = {
  ApprovalType.refund: 'Refund',
  ApprovalType.discount: 'Discount',
  ApprovalType.feeWaiver: 'Fee waiver',
  ApprovalType.deleteStudent: 'Delete student',
  ApprovalType.payrollPayment: 'Salary payment',
  ApprovalType.other: 'Other',
};

/// Types whose rule (required + threshold) the owner can set; `other` always goes to the owner.
const configurableApprovalTypes = [ApprovalType.refund, ApprovalType.discount, ApprovalType.feeWaiver, ApprovalType.deleteStudent, ApprovalType.payrollPayment];

/// Types with an amount (threshold makes sense).
const amountApprovalTypes = {ApprovalType.refund, ApprovalType.discount, ApprovalType.feeWaiver, ApprovalType.payrollPayment};

ApprovalType approvalTypeOf(Object? key) => approvalTypeKeys.entries.where((e) => e.value == key).firstOrNull?.key ?? ApprovalType.other;

class ApprovalRule {
  final bool required;
  final int threshold; // paise; a request is needed when amount >= threshold
  const ApprovalRule(this.required, [this.threshold = 0]);
  Map<String, dynamic> toJson() => {'required': required, 'threshold': threshold};
}

/// `owner_settings.approval_rules` JSON → rules (missing types = not required).
Map<ApprovalType, ApprovalRule> parseApprovalRules(Object? json) => {
      for (final t in configurableApprovalTypes)
        t: switch (json is Map ? json[approvalTypeKeys[t]] : null) {
          final Map r => ApprovalRule(r['required'] == true, (r['threshold'] as num?)?.toInt() ?? 0),
          _ => const ApprovalRule(false),
        },
    };

Map<String, dynamic> approvalRulesJson(Map<ApprovalType, ApprovalRule> rules) => {for (final e in rules.entries) approvalTypeKeys[e.key]!: e.value.toJson()};

/// Same rule as the SQL `approval_required()`: never for the owner; else required && amount >= threshold.
bool ruleNeedsApproval(Map<ApprovalType, ApprovalRule> rules, ApprovalType type, int? amountPaise, {required bool isOwner}) {
  if (isOwner) return false;
  if (type == ApprovalType.other) return true;
  final r = rules[type];
  return r != null && r.required && (amountPaise ?? 0) >= r.threshold;
}

/// Human lines for a request payload (approval detail sheet).
List<(String, String)> describeApprovalPayload(ApprovalType type, Map<String, dynamic> p) {
  String s(String k) => '${p[k] ?? ''}'.trim();
  final out = <(String, String)>[];
  void add(String label, String value) {
    if (value.isNotEmpty) out.add((label, value));
  }

  add('Student', s('student_name'));
  add('Tutor', s('tutor_name'));
  final m = (p['month'] as num?)?.toInt();
  final y = (p['year'] as num?)?.toInt();
  if (m != null && m >= 1 && m <= 12 && y != null) add('Month', '${monthNames[m - 1]} $y');
  if (p['discount'] is num) add('Discount', formatRupees(p['discount'] as num));
  if (p['discount_value'] is num) {
    add('Discount', p['discount_type'] == 'percent' ? '${p['discount_value']}% every month' : '${formatRupees(p['discount_value'] as num)} every month');
    add('From', s('valid_from'));
    add('Until', s('valid_to').isEmpty ? 'No end date' : s('valid_to'));
  }
  switch (type) {
    case ApprovalType.payrollPayment:
      add('Paid on', s('paid_on'));
      add('Method', s('method').toUpperCase());
      add('Reference', s('reference'));
    case ApprovalType.refund || ApprovalType.discount:
      add('Payment', s('payment_id').isEmpty ? '' : '#${s('payment_id').substring(0, s('payment_id').length.clamp(0, 8))}');
    default:
      break;
  }
  return out;
}

/// Whether the signed-in user must ask the owner before doing [type] for [amountPaise]. Asks the database
/// (`approval_required`), so the owner check and the threshold are the server's. False until the migration runs.
Future<bool> needsApproval(ApprovalType type, [int? amountPaise]) async {
  if (type == ApprovalType.other) return true;
  try {
    final r = await supabase.rpc('approval_required', params: {'p_type': approvalTypeKeys[type], 'p_amount': amountPaise ?? 0});
    return r == true;
  } catch (e) {
    if (isMissingSchema(e)) return false;
    rethrow;
  }
}

/// Files a request for the owner; returns its id. Uses the server route (it also notifies the owner); falls back to
/// a direct insert while that route is not deployed.
Future<String> requestApproval({
  required ApprovalType type,
  required String summary,
  Map<String, dynamic> payload = const {},
  int? amountPaise,
  String? reason,
}) async {
  final body = {
    'type': approvalTypeKeys[type],
    'summary': summary.trim(),
    'payload': payload,
    'amount': ?amountPaise,
    if ((reason ?? '').trim().isNotEmpty) 'reason': reason!.trim(),
  };
  try {
    final res = await api<Map<String, dynamic>>('/api/admin/approvals', method: 'POST', body: body, timeout: const Duration(seconds: 45));
    return '${res['id']}';
  } on ApiError catch (e) {
    if (e.status != 404) rethrow;
  }
  final row = await supabase.from('approval_requests').insert(body).select('id').single();
  return '${row['id']}';
}

/// Call before a guarded action. Returns true when the user may go ahead now (no approval needed). Otherwise asks
/// for a reason, files the request, toasts the outcome and returns false.
Future<bool> approvalGate(
  BuildContext context,
  WidgetRef ref, {
  required ApprovalType type,
  required String summary,
  Map<String, dynamic> payload = const {},
  int? amountPaise,
}) async {
  final toast = ref.read(toastProvider);
  final bool needed;
  try {
    needed = await needsApproval(type, amountPaise);
  } catch (e) {
    toast.error('Could not check approval rules', errorMessage(e));
    return false;
  }
  if (!needed) return true;
  if (!context.mounted) return false;
  final reason = await showAppSheet<String>(
    context,
    title: 'Owner approval needed',
    subtitle: '${approvalTypeLabels[type]}${amountPaise != null && amountPaise > 0 ? ' of ${formatRupees(amountPaise)}' : ''} needs the owner\'s OK. Send a request?',
    builder: (_) => const _ReasonForm(),
  );
  if (reason == null) return false;
  try {
    await requestApproval(type: type, summary: summary, payload: payload, amountPaise: amountPaise, reason: reason);
    toast.success('Sent for approval', 'The owner will see it in Approvals. It happens once they approve.');
  } catch (e) {
    toast.error('Could not send the request', errorMessage(e));
  }
  return false;
}

class _ReasonForm extends StatefulWidget {
  const _ReasonForm();
  @override
  State<_ReasonForm> createState() => _ReasonFormState();
}

class _ReasonFormState extends State<_ReasonForm> {
  final _c = TextEditingController();
  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: Spacing.md,
        children: [
          AppInput(label: 'Reason for the owner', controller: _c, multiline: true, maxLength: 500, hint: 'Optional, but helps the owner decide quickly'),
          AppButton(title: 'Send request', fullWidth: true, onPressed: () => Navigator.of(context).pop(_c.text.trim())),
        ],
      );
}
