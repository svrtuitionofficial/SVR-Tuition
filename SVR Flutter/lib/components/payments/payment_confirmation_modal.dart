/// Port of RN `components/payments/PaymentConfirmationModal.tsx`: UPI app chooser (official logos), QR,
/// UPI-ID copy, proof screenshot upload, UTR entry and the submit flow (RPC / API fallback), plus the
/// process-death resume via `lib/upi_payment.dart`.
library;

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../core/api.dart';
import '../../core/supabase.dart';
import '../../lib/date_utils.dart' hide formatDateISO;
import '../../lib/device_profile.dart';
import '../../lib/images.dart';
import '../../lib/file_validation.dart';
import '../../lib/upi_payment.dart';
import '../../lib/upload.dart';
import '../../lib/whatsapp.dart';
import '../../theme/theme.dart';
import '../../ui/ui.dart';

const _mono = TextStyle(fontFamily: 'monospace', fontFamilyFallback: ['Menlo', 'Courier']);

enum _PayTab { apps, qr, details }

enum _CopyField { upi, phone }

enum _UpiApp { gpay, phonepe, paytm, generic }

String _hhmm(DateTime d) => '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';

/// JS `String(n)`: 1000 → "1000", 1000.5 → "1000.5".
String _numStr(num n) => n == n.truncate() ? n.toInt().toString() : n.toString();

/// JS `parseFloat`: leading numeric prefix, else null (NaN).
double? _parseFloat(String s) {
  final m = RegExp(r'^\s*[+-]?(?:\d+\.?\d*|\.\d+)(?:[eE][+-]?\d+)?').firstMatch(s);
  return m == null ? null : double.tryParse(m[0]!.trim());
}

/// Opens the modal as a bottom sheet. Resolves when it closes; the pending-UPI marker is cleared on every
/// normal close (RN `close`), and only survives when Android kills the app mid-payment.
Future<void> showPaymentConfirmationModal(
  BuildContext context, {
  required String? paymentId,
  String? studentId,
  int? month,
  int? year,
  List<PendingUpiMonth>? monthsList,
  required String paymentLabel,
  required int dueAmountPaise,
  String? studentLabel,
  VoidCallback? onOpenGPayAgain,
  required VoidCallback onSaved,
}) async {
  await showAppSheet<void>(
    context,
    scroll: false,
    builder: (_) => PaymentConfirmationModal(
      paymentId: paymentId,
      studentId: studentId,
      month: month,
      year: year,
      monthsList: monthsList,
      paymentLabel: paymentLabel,
      dueAmountPaise: dueAmountPaise,
      studentLabel: studentLabel,
      onOpenGPayAgain: onOpenGPayAgain,
      onSaved: onSaved,
    ),
  );
  await clearPendingUpi();
}

/// Admin UPI accounts, read once per session window (see the modal's effect).
({DateTime at, List<UpiAccount> accounts})? _upiAccountsCache;

class PaymentConfirmationModal extends HookConsumerWidget {
  final String? paymentId;
  final String? studentId;
  final int? month;
  final int? year;
  final List<PendingUpiMonth>? monthsList;
  final String paymentLabel;
  final int dueAmountPaise;
  final String? studentLabel;
  final VoidCallback? onOpenGPayAgain;
  /// Called after payment submission succeeds (after the sheet has popped).
  final VoidCallback onSaved;

  const PaymentConfirmationModal({
    super.key,
    required this.paymentId,
    this.studentId,
    this.month,
    this.year,
    this.monthsList,
    required this.paymentLabel,
    required this.dueAmountPaise,
    this.studentLabel,
    this.onOpenGPayAgain,
    required this.onSaved,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    final toast = ref.read(toastProvider);

    final rupees = dueAmountPaise > 0 ? dueAmountPaise / 100 : 0.0;
    final rupeesLabel = formatIndianNumber(rupees);

    final activeTab = useState(_PayTab.apps);
    final transactionId = useTextEditingController();
    final paidAmount = useState(rupees > 0 ? _numStr(rupees) : '');
    final paidDate = useState(formatDateISO(DateTime.now()));
    final paidTime = useState(_hhmm(DateTime.now()));
    final saving = useState(false);
    final uploadingProof = useState(false);
    final proofFile = useState<PickedFile?>(null);
    final proofUrl = useState<String?>(null);
    final accounts = useState<List<UpiAccount>>(_upiAccountsCache?.accounts ?? defaultUpiAccounts);
    final activeAccountIndex = useState(0);
    final copiedField = useState<_CopyField?>(null);
    final copyTimer = useRef<Timer?>(null);

    // Admin-configured UPI accounts (chat_settings.payment_upi_config); defaults otherwise.
    // Cached for the session (10 min): reopening the modal paints the configured account at once, no re-read.
    useEffect(() {
      final hit = _upiAccountsCache;
      if (hit != null && DateTime.now().difference(hit.at) < const Duration(minutes: 10)) return null;
      var active = true;
      () async {
        try {
          final data = await supabase.from('chat_settings').select('setting_value').eq('setting_key', upiConfigSettingKey).maybeSingle();
          final val = data?['setting_value'];
          final cfg = val is Map ? PaymentGatewaysConfig.fromJson(val.cast<String, dynamic>()) : null;
          final list = cfg != null && cfg.accounts.isNotEmpty ? cfg.accounts : defaultUpiAccounts;
          _upiAccountsCache = (at: DateTime.now(), accounts: list);
          if (active && cfg != null && cfg.accounts.isNotEmpty) accounts.value = cfg.accounts;
        } catch (_) {
          // use defaults
        }
      }();
      return () => active = false;
    }, const []);

    // Came back after Android killed the app while the UPI app was open: restore the same amount/account.
    useEffect(() {
      var active = true;
      getPendingUpi(studentId).then((p) {
        if (!active || p == null || p.target.label != paymentLabel) return;
        if (p.paidAmount.isNotEmpty) paidAmount.value = p.paidAmount;
        activeAccountIndex.value = p.accountIndex;
        toast.info('Finish your payment', 'Enter the UPI transaction ID (UTR) and submit.');
      });
      return () {
        active = false;
        copyTimer.value?.cancel();
      };
    }, const []);

    final activeAccount = activeAccountIndex.value < accounts.value.length ? accounts.value[activeAccountIndex.value] : defaultUpiAccounts[0];

    void toggleAccount() {
      final next = (activeAccountIndex.value + 1) % accounts.value.length;
      activeAccountIndex.value = next;
      toast.info('Switched to ${accounts.value[next].label}');
    }

    // Generate deep links with real amount
    final custom = _parseFloat(paidAmount.value);
    final payRupees = custom != null && custom > 0 ? custom : rupees;
    // "SVR <code> <MMM yy>" lands in the bank statement narration, so statement matching can pair this credit
    // with the student even when the family never types the UTR.
    final sid = studentId;
    final note = sid != null && sid.isNotEmpty ? upiReference(studentId: sid, month: month, year: year) : 'Fee - $paymentLabel';
    final opts = GPayDeepLinkOptions(amountRupees: payRupees, transactionNote: note);
    final gpayLink = buildGPayDeepLink(opts, activeAccount);
    final phonepeLink = buildPhonePeDeepLink(opts, activeAccount);
    final paytmLink = buildPaytmDeepLink(opts, activeAccount);
    final genericUpiLink = buildGenericUpiLink(opts, activeAccount);
    final upiUri = genericUpiLink;

    Future<void> handleLaunchApp(_UpiApp app) async {
      final (url, name) = switch (app) {
        _UpiApp.gpay => (gpayLink, 'Google Pay'),
        _UpiApp.phonepe => (phonepeLink, 'PhonePe'),
        _UpiApp.paytm => (paytmLink, 'Paytm'),
        _UpiApp.generic => (genericUpiLink, 'UPI App'),
      };
      try {
        if (studentId != null) {
          await savePendingUpi(
            studentId: studentId!,
            target: PendingUpiTarget(paymentId: paymentId, month: month, year: year, monthsList: monthsList, amountPaise: dueAmountPaise, label: paymentLabel),
            paidAmount: paidAmount.value,
            accountIndex: activeAccountIndex.value,
          );
        }
        if (!await openUpiLink(url)) throw Exception('launch failed');
      } catch (_) {
        toast.error('Could not launch $name. Please scan QR or copy UPI ID.');
      }
    }

    Future<void> handleCopy(String textToCopy, _CopyField field) async {
      await Clipboard.setData(ClipboardData(text: textToCopy));
      copiedField.value = field;
      toast.success('Copied to clipboard');
      copyTimer.value?.cancel();
      copyTimer.value = Timer(const Duration(seconds: 2), () {
        if (context.mounted) copiedField.value = null;
      });
    }

    void copyUpi() => handleCopy(activeAccount.upiId, _CopyField.upi);
    void copyPhone() => handleCopy(activeAccount.phone, _CopyField.phone);

    Future<void> handleAttachProof(ImageSourceKind source) async {
      try {
        final file = await pickImage(source, context);
        if (file == null) return;
        proofFile.value = file;
        uploadingProof.value = true;
        // `<student_id>/...` is the payment-proofs path convention Storage RLS keys access on.
        final res = await uploadFile(file, UploadEntityType.paymentProof, subPath: studentId?.isNotEmpty == true ? studentId! : 'general');
        if (!context.mounted) return;
        proofUrl.value = res.url;
        toast.success('Screenshot uploaded successfully');
      } on UploadCancelledError {
        return;
      } catch (e) {
        toast.error(errorMessage(e, 'Could not upload screenshot'));
      } finally {
        if (context.mounted) uploadingProof.value = false;
      }
    }

    void handlePickProof() => handleAttachProof(ImageSourceKind.library);

    Future<void> handleShareWhatsApp() async {
      final period = paymentLabel.isNotEmpty ? paymentLabel : 'Tuition Fee';
      final student = studentLabel?.isNotEmpty == true ? studentLabel! : 'Student';
      final txn = transactionId.text.trim();
      final utrText = txn.isNotEmpty ? '\nUTR: $txn' : '';
      final text = 'Hi SVR Tuition, I have paid the tuition fee of ₹${_numStr(payRupees)} for $student ($period) to ${activeAccount.upiId}.$utrText\nPlease verify and clear the bill. Thank you!';
      final ok = await openWhatsApp(activeAccount.phone, text);
      if (!ok) toast.error('Could not open WhatsApp.');
    }

    Future<void> onConfirmPayment() async {
      final txn = transactionId.text.trim();
      final enteredRupees = _parseFloat(paidAmount.value);
      if (enteredRupees == null || enteredRupees <= 0) {
        toast.error('Please enter a valid payment amount.');
        return;
      }

      saving.value = true;
      try {
        final paidAt = DateTime.parse('${paidDate.value}T${paidTime.value.isNotEmpty ? paidTime.value : '12:00'}:00');
        final paidAtIso = paidAt.toUtc().toIso8601String();
        final notesParts = [
          'Via UPI to ${activeAccount.label} (${activeAccount.upiId})',
          'Amount: INR ${formatIndianNumber(enteredRupees)}',
        ];
        if (txn.isNotEmpty) notesParts.add('UTR: $txn');

        final finalTxn = txn.isNotEmpty ? '$txn${activeAccountIndex.value > 0 ? ' (Backup UPI)' : ''}' : 'UPI-${activeAccount.id.toUpperCase()}';
        final amountPaise = (enteredRupees * 100).round();
        final hasMonthYear = month != null && month != 0 && year != null && year != 0;

        Future<void> submitRpc({required int m, required int y, required int amount, required String notes}) => supabase.rpc('submit_student_payment', params: {
              'p_student_id': studentId,
              'p_month': m,
              'p_year': y,
              'p_amount': amount,
              'p_transaction_id': finalTxn,
              'p_proof_url': proofUrl.value?.isNotEmpty == true ? proofUrl.value : null,
              'p_paid_at': paidAtIso,
              'p_notes': notes,
            });

        final months = monthsList;
        if (months != null && months.isNotEmpty && studentId != null) {
          // Multi-month or bulk dues payment: submit each month with the same transaction & proof
          var submittedAny = false;
          final failedMonths = <String>[];
          for (final item in months) {
            try {
              await submitRpc(m: item.month, y: item.year, amount: item.amountPaise, notes: '$paymentLabel • ${notesParts.join(' • ')}');
              submittedAny = true;
            } catch (itemErr) {
              debugPrint('[PaymentModal] submit failed for ${item.month}/${item.year}: $itemErr');
              failedMonths.add('${item.month}/${item.year}');
            }
          }
          if (!submittedAny) throw Exception('Failed to record fee submission');
          if (failedMonths.isNotEmpty) {
            // Some months are recorded, some are not: say exactly which, instead of "Payment submitted!" for all.
            throw Exception('Recorded ${months.length - failedMonths.length} of ${months.length} months. Not recorded: ${failedMonths.join(', ')}. Please submit those months again.');
          }
        } else if (paymentId != null) {
          try {
            await api<Object?>('/api/payments/attempt', method: 'POST', body: {
              'paymentId': paymentId,
              'transactionId': finalTxn,
              'amountPaid': amountPaise,
              'paidAt': paidAtIso,
              if (proofUrl.value != null && proofUrl.value!.isNotEmpty) 'proofUrl': proofUrl.value,
            });
          } catch (e) {
            // Only an unreachable server falls back to the RPC. A 4xx is the server rejecting this attempt
            // (duplicate, wrong amount, locked account); replaying it through the RPC would file a second
            // pending row and still toast "Payment submitted!". Surface the server's own message instead.
            if (!isNetworkError(e) || studentId == null || !hasMonthYear) rethrow;
            await submitRpc(m: month!, y: year!, amount: amountPaise, notes: notesParts.join(' • '));
          }
        } else if (studentId != null && hasMonthYear) {
          await submitRpc(m: month!, y: year!, amount: amountPaise, notes: notesParts.join(' • '));
        } else {
          toast.error('Unable to match fee period.');
          return;
        }

        toast.success('Payment submitted! Awaiting verification.');
        await clearPendingUpi();
        if (context.mounted) Navigator.of(context).pop();
        onSaved();
      } catch (e) {
        toast.error(errorMessage(e, 'Failed to save payment'));
      } finally {
        if (context.mounted) saving.value = false;
      }
    }

    final busy = saving.value || uploadingProof.value;
    final emerald = isDark ? Palette.emerald[400]! : Palette.emerald[600]!;
    final hairline = 1 / MediaQuery.devicePixelRatioOf(context);

    Widget appTile(String asset, _UpiApp app) => Expanded(
          child: Tap(
            onTap: () => handleLaunchApp(app),
            semanticsLabel: switch (app) { _UpiApp.gpay => 'Pay with Google Pay', _UpiApp.phonepe => 'Pay with PhonePe', _UpiApp.paytm => 'Pay with Paytm', _UpiApp.generic => 'Pay with any UPI app' },
            child: Container(
              height: 60,
              padding: const EdgeInsets.symmetric(horizontal: Spacing.md),
              decoration: BoxDecoration(
                color: Palette.white,
                borderRadius: BorderRadius.circular(Radii.xl),
                border: Border.all(color: isDark ? const Color.fromRGBO(255, 255, 255, 0.1) : const Color(0xffe2e8f0)),
                boxShadow: perfBudget.shadows ? const [BoxShadow(color: Color(0x0a0f172a), blurRadius: 4, offset: Offset(0, 2))] : null,
              ),
              child: Stack(
                children: [
                  Center(child: FractionallySizedBox(widthFactor: 0.78, child: Image.asset(asset, height: 32, fit: BoxFit.contain, cacheWidth: cacheWidthFor(context, 92)))),
                  const Positioned(top: 6, right: 8, child: Icon(LucideIcons.arrowUpRight, size: 15, color: Color(0xff64748b))),
                ],
              ),
            ),
          ),
        );

    Widget detailRow(String label, String value, _CopyField field, VoidCallback onCopy) {
      final copied = copiedField.value == field;
      return Container(
        padding: const EdgeInsets.all(Spacing.md),
        decoration: BoxDecoration(color: c.surface, borderRadius: BorderRadius.circular(Radii.lg), border: Border.all(color: c.border)),
        child: Row(
          spacing: Spacing.md,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  AppText(label, variant: TextVariant.caption, tone: TextTone.muted, fontSize: 10, fontWeight: FontWeight.w600),
                  AppText(value, fontWeight: FontWeight.w700, style: _mono),
                ],
              ),
            ),
            AppButton(
              title: copied ? 'Copied!' : 'Copy',
              size: ButtonSize.sm,
              variant: copied ? ButtonVariant.primary : ButtonVariant.outline,
              onPressed: onCopy,
              icon: copied ? const Icon(LucideIcons.check, size: 12, color: Palette.white) : Icon(LucideIcons.copy, size: 12, color: c.foreground),
            ),
          ],
        ),
      );
    }

    final body = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Sleek Modern Header Card
        Container(
          padding: const EdgeInsets.all(Spacing.md),
          decoration: BoxDecoration(
            color: isDark ? const Color.fromRGBO(30, 41, 59, 0.7) : Palette.white,
            borderRadius: BorderRadius.circular(Radii.xl),
            border: Border.all(color: isDark ? const Color.fromRGBO(51, 65, 85, 0.7) : const Color(0xffe2e8f0)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: Spacing.sm,
            children: [
              Row(
                spacing: Spacing.sm,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        AppText(paymentLabel, variant: TextVariant.label, fontSize: 13, fontWeight: FontWeight.w700, maxLines: 1),
                        if (studentLabel != null && studentLabel!.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(top: 2),
                            child: Row(
                              spacing: 4,
                              children: [
                                Icon(LucideIcons.user, size: 12, color: c.mutedForeground),
                                Flexible(child: AppText(studentLabel!, variant: TextVariant.caption, tone: TextTone.muted, maxLines: 1)),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                  Text('₹$rupeesLabel', style: TextStyle(fontSize: 26, fontWeight: FontWeight.w900, letterSpacing: -0.5, color: emerald)),
                ],
              ),
              // Minimalist Account Row
              Container(
                padding: const EdgeInsets.only(top: Spacing.xs + 2),
                decoration: BoxDecoration(border: Border(top: BorderSide(width: hairline, color: isDark ? const Color.fromRGBO(51, 65, 85, 0.5) : const Color(0xfff1f5f9)))),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Flexible(
                      child: Text.rich(
                        TextSpan(
                          text: 'To: ',
                          style: textStyleFor(TextVariant.caption, c, TextTone.muted).copyWith(fontSize: 11),
                          children: [TextSpan(text: activeAccount.upiId, style: textStyleFor(TextVariant.caption, c).copyWith(fontWeight: FontWeight.w700).merge(_mono))],
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (accounts.value.length > 1)
                      Tap(
                        onTap: toggleAccount,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: Spacing.xs + 2, vertical: 2),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            spacing: 4,
                            children: [
                              Icon(LucideIcons.refreshCw, size: 11, color: Palette.blue[600]),
                              AppText('Switch Account', variant: TextVariant.caption, color: Palette.blue[600], fontWeight: FontWeight.w700, fontSize: 11),
                            ],
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: Spacing.md),

        // Clean Mode Switcher
        Container(
          padding: const EdgeInsets.all(3),
          decoration: BoxDecoration(color: isDark ? const Color.fromRGBO(30, 41, 59, 0.7) : Palette.slate[100], borderRadius: BorderRadius.circular(Radii.lg)),
          child: Row(
            spacing: 3,
            children: [
              for (final (tab, label) in const [(_PayTab.apps, '1-Tap Pay'), (_PayTab.qr, 'Scan QR'), (_PayTab.details, 'UPI ID')])
                Expanded(
                  child: Tap(
                    onTap: () => activeTab.value = tab,
                    child: Container(
                      constraints: const BoxConstraints(minHeight: 34),
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: activeTab.value == tab ? c.card : Colors.transparent,
                        borderRadius: BorderRadius.circular(Radii.md),
                        boxShadow: activeTab.value == tab && perfBudget.shadows ? const [BoxShadow(color: Color(0x14000000), blurRadius: 3)] : null,
                      ),
                      child: AppText(
                        label,
                        variant: TextVariant.label,
                        fontSize: 12,
                        fontWeight: activeTab.value == tab ? FontWeight.w700 : FontWeight.w500,
                        color: activeTab.value == tab ? c.foreground : c.mutedForeground,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: Spacing.md),

        // Tab 1: 1-Tap UPI Apps with REAL Official Logos
        if (activeTab.value == _PayTab.apps)
          Column(
            spacing: Spacing.sm,
            children: [
              Row(spacing: Spacing.sm, children: [appTile('assets/logos/gpay.png', _UpiApp.gpay), appTile('assets/logos/phonepe.png', _UpiApp.phonepe)]),
              Row(spacing: Spacing.sm, children: [appTile('assets/logos/paytm.png', _UpiApp.paytm), appTile('assets/logos/upi.png', _UpiApp.generic)]),
            ],
          ),

        // Tab 2: Scan QR
        if (activeTab.value == _PayTab.qr)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: Spacing.xs),
            child: Column(
              spacing: Spacing.sm,
              children: [
                Container(
                  padding: const EdgeInsets.all(Spacing.md),
                  decoration: BoxDecoration(color: Palette.white, borderRadius: BorderRadius.circular(Radii.xl), border: Border.all(color: c.border)),
                  child: QrImageView(
                    data: upiUri,
                    size: 180,
                    padding: EdgeInsets.zero,
                    backgroundColor: Palette.white,
                    eyeStyle: const QrEyeStyle(eyeShape: QrEyeShape.square, color: Color(0xff0f172a)),
                    dataModuleStyle: const QrDataModuleStyle(dataModuleShape: QrDataModuleShape.square, color: Color(0xff0f172a)),
                  ),
                ),
                Column(
                  spacing: 2,
                  children: [
                    AppText('₹$rupeesLabel', variant: TextVariant.heading, fontWeight: FontWeight.w800, color: emerald),
                    AppText(activeAccount.upiId, variant: TextVariant.caption, tone: TextTone.muted, fontSize: 11, style: _mono),
                  ],
                ),
                SizedBox(
                  width: 160,
                  child: AppButton(
                    title: copiedField.value == _CopyField.upi ? 'Copied UPI ID! ✓' : 'Copy UPI ID',
                    variant: ButtonVariant.outline,
                    size: ButtonSize.sm,
                    onPressed: copyUpi,
                    icon: copiedField.value == _CopyField.upi ? Icon(LucideIcons.check, size: 13, color: Palette.emerald[600]) : Icon(LucideIcons.copy, size: 13, color: c.foreground),
                  ),
                ),
              ],
            ),
          ),

        // Tab 3: UPI ID Details
        if (activeTab.value == _PayTab.details)
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: Spacing.sm,
            children: [
              detailRow('UPI ID (VPA)', activeAccount.upiId, _CopyField.upi, copyUpi),
              detailRow('Mobile Number', activeAccount.phone, _CopyField.phone, copyPhone),
            ],
          ),

        // Discreet Backup Switcher
        if (accounts.value.length > 1)
          Padding(
            padding: const EdgeInsets.only(top: Spacing.md, bottom: 2),
            child: activeAccountIndex.value == 0
                ? Center(
                    child: Tap(
                      onTap: toggleAccount,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: Text.rich(
                          TextSpan(
                            text: 'Having trouble? ',
                            style: textStyleFor(TextVariant.caption, c, TextTone.muted).copyWith(fontSize: 11),
                            children: [TextSpan(text: 'Switch to ${accounts.value[1].label}', style: textStyleFor(TextVariant.caption, c).copyWith(color: Palette.blue[600], fontWeight: FontWeight.w700))],
                          ),
                        ),
                      ),
                    ),
                  )
                : Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(horizontal: Spacing.sm, vertical: 4),
                    decoration: BoxDecoration(color: isDark ? const Color.fromRGBO(16, 185, 129, 0.1) : const Color(0xffecfdf5), borderRadius: BorderRadius.circular(Radii.full)),
                    child: Row(
                      spacing: 6,
                      children: [
                        Icon(LucideIcons.circleCheck, size: 13, color: Palette.emerald[600]),
                        Expanded(child: AppText('Using ${activeAccount.label}', variant: TextVariant.caption, color: Palette.emerald[700], fontWeight: FontWeight.w600, fontSize: 11)),
                        Tap(onTap: () => activeAccountIndex.value = 0, child: AppText('Revert', variant: TextVariant.caption, color: Palette.blue[600], fontWeight: FontWeight.w700, fontSize: 11)),
                      ],
                    ),
                  ),
          ),

        // Confirmation & Verification
        Container(
          margin: const EdgeInsets.only(top: Spacing.sm),
          padding: const EdgeInsets.only(top: Spacing.md),
          decoration: BoxDecoration(border: Border(top: BorderSide(width: hairline, color: c.border))),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: Spacing.sm,
            children: [
              const AppText('Confirm Payment', variant: TextVariant.label, fontWeight: FontWeight.w700, fontSize: 13),

              // Screenshot Uploader or Preview
              if (proofFile.value != null && proofUrl.value != null)
                Container(
                  padding: const EdgeInsets.all(Spacing.xs + 2),
                  decoration: BoxDecoration(
                    color: isDark ? const Color.fromRGBO(16, 185, 129, 0.1) : const Color(0xffecfdf5),
                    borderRadius: BorderRadius.circular(Radii.md),
                    border: Border.all(color: Palette.emerald[500]!),
                  ),
                  child: Row(
                    spacing: Spacing.sm,
                    children: [
                      // A 12 MP camera shot decoded at full size for a 36 dp chip is ~48 MB of heap on a 2 GB phone.
                      ClipRRect(
                        borderRadius: BorderRadius.circular(Radii.sm),
                        child: Image.file(File(proofFile.value!.uri), width: 36, height: 36, fit: BoxFit.cover, cacheWidth: cacheWidthFor(context, 36)),
                      ),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            AppText('Receipt Attached', variant: TextVariant.label, color: Palette.emerald[700], fontWeight: FontWeight.w700, fontSize: 12, maxLines: 1),
                            AppText(proofFile.value!.name, variant: TextVariant.caption, tone: TextTone.muted, fontSize: 11, maxLines: 1),
                          ],
                        ),
                      ),
                      AppIconButton(
                        label: 'Remove',
                        size: 32,
                        onPressed: () {
                          proofFile.value = null;
                          proofUrl.value = null;
                        },
                        icon: Icon(LucideIcons.trash2, size: 15, color: c.destructive),
                      ),
                    ],
                  ),
                )
              else
                AppButton(
                  title: uploadingProof.value ? 'Uploading Receipt...' : 'Attach Receipt Screenshot (Optional)',
                  variant: ButtonVariant.outline,
                  size: ButtonSize.sm,
                  onPressed: handlePickProof,
                  disabled: busy,
                  loading: uploadingProof.value,
                  icon: Icon(LucideIcons.camera, size: 14, color: c.foreground),
                ),

              AppInput(
                placeholder: '12-digit UTR Number',
                controller: transactionId,
                enabled: !busy,
                textCapitalization: TextCapitalization.characters,
              ),

              Row(
                spacing: Spacing.sm,
                children: [
                  Expanded(child: DateField(value: paidDate.value, onChanged: (v) => paidDate.value = v, maximumDate: DateTime.now(), disabled: saving.value)),
                  Expanded(child: DateField(value: paidTime.value, onChanged: (v) => paidTime.value = v, mode: DateFieldMode.time, disabled: saving.value)),
                ],
              ),

              Padding(
                padding: const EdgeInsets.only(top: Spacing.xs),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: Spacing.xs,
                  children: [
                    AppButton(
                      title: saving.value ? 'Submitting...' : "I've Paid ₹$rupeesLabel",
                      onPressed: onConfirmPayment,
                      loading: saving.value,
                      disabled: busy,
                      color: Palette.emerald[600],
                      icon: const Icon(LucideIcons.circleCheck, size: 16, color: Palette.white),
                    ),
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Center(
                        child: Tap(
                          onTap: handleShareWhatsApp,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 4),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              spacing: 6,
                              children: [
                                Image.asset('assets/logos/whatsapp.png', width: 16, height: 16, fit: BoxFit.contain, cacheWidth: cacheWidthFor(context, 16)),
                                AppText('Share receipt on WhatsApp', variant: TextVariant.caption, color: Palette.emerald[700], fontWeight: FontWeight.w600, fontSize: 11),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );

    // RN Sheet: `onClose` is a no-op while saving/uploading (back, barrier and the X are all blocked).
    // Back + barrier go through `maybePop` (PopScope); the sheet's swipe-down calls `Navigator.pop`
    // directly, so claim the vertical drag ourselves while busy.
    return PopScope(
      canPop: !busy,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onVerticalDragStart: busy ? (_) {} : null,
        onVerticalDragUpdate: busy ? (_) {} : null,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.only(bottom: Spacing.sm),
              child: Row(
                spacing: Spacing.md,
                children: [
                  const Expanded(child: AppText('Pay Tuition Fee', variant: TextVariant.heading)),
                  AppIconButton(label: 'Close', size: 40, onPressed: busy ? null : () => Navigator.of(context).pop(), icon: Icon(LucideIcons.x, size: 20, color: c.mutedForeground)),
                ],
              ),
            ),
            Flexible(child: SingleChildScrollView(keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag, child: body)),
          ],
        ),
      ),
    );
  }
}
