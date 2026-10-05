import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../../core/api.dart';
import '../../../core/supabase.dart';
import '../../../lib/upi_payment.dart';
import '../../../theme/theme.dart';
import '../../../ui/ui.dart';
import 'payments_common.dart';

/// "UPI & Dual QR Setup" sheet. Resolves with the saved accounts, or null when cancelled.
Future<List<UpiAccount>?> showUpiConfigSheet(BuildContext context, {required List<UpiAccount> accounts}) => showAppSheet<List<UpiAccount>>(
  context,
  title: 'UPI & Dual QR Setup',
  subtitle: 'Manage Primary & Backup UPI accounts. If bank servers are busy or a scanner fails, students can switch to the backup QR.',
  scroll: false,
  builder: (_) => _UpiSheet(initial: accounts),
);

UpiAccount _with(UpiAccount a, {String? label, String? upiId, String? phone, String? merchantName}) => UpiAccount(
  id: a.id,
  label: label ?? a.label,
  upiId: upiId ?? a.upiId,
  phone: phone ?? a.phone,
  merchantName: merchantName ?? a.merchantName,
  isDefault: a.isDefault,
);

class _UpiSheet extends HookConsumerWidget {
  final List<UpiAccount> initial;
  const _UpiSheet({required this.initial});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final toast = ref.read(toastProvider);
    final accounts = useState<List<UpiAccount>>(initial);
    final saving = useState(false);

    Future<void> save() async {
      for (var i = 0; i < accounts.value.length; i++) {
        final a = accounts.value[i];
        if (!isValidUpiId(a.upiId)) {
          toast.error('Account #${i + 1}: Enter a valid UPI ID like name@okhdfcbank or 98xxxxxx10@ybl');
          return;
        }
        if (a.phone.replaceAll(RegExp(r'\D'), '').length < 10) {
          toast.error('Account #${i + 1}: Valid 10-digit phone number is required');
          return;
        }
      }
      saving.value = true;
      // Saved trimmed: a trailing space in a UPI ID makes every QR / pay link fail.
      final clean = [
        for (final a in accounts.value) _with(a, upiId: a.upiId.trim(), phone: a.phone.trim(), label: a.label.trim(), merchantName: a.merchantName.trim()),
      ];
      try {
        await supabase.from('chat_settings').upsert({
          'setting_key': upiConfigSettingKey,
          'setting_value': {'accounts': clean.map((a) => a.toJson()).toList()},
          'updated_at': DateTime.now().toUtc().toIso8601String(),
        }, onConflict: 'setting_key');
        toast.success('UPI & QR settings updated! Students will now see these options.');
        if (context.mounted) Navigator.of(context).pop(clean);
      } catch (err) {
        toast.error(errorMessage(err, 'Failed to save UPI config'));
      } finally {
        if (context.mounted) saving.value = false;
      }
    }

    void add() {
      if (accounts.value.length >= 3) {
        toast.error('Maximum 3 UPI accounts supported');
        return;
      }
      final newIdx = accounts.value.length + 1;
      accounts.value = [
        ...accounts.value,
        UpiAccount(
          id: 'backup_${DateTime.now().millisecondsSinceEpoch}',
          label: 'Backup UPI #$newIdx',
          upiId: '',
          phone: '',
          merchantName: 'SVR Tuition',
          isDefault: false,
        ),
      ];
    }

    void remove(int index) {
      if (accounts.value.length <= 1) {
        toast.error('At least 1 UPI account is required');
        return;
      }
      accounts.value = [
        for (var i = 0; i < accounts.value.length; i++)
          if (i != index) accounts.value[i],
      ];
    }

    void update(int index, UpiAccount next) {
      final copy = [...accounts.value];
      copy[index] = next;
      accounts.value = copy;
    }

    return SheetForm(
      busy: saving.value,
      footer: Row(
        spacing: Spacing.sm,
        children: [
          Expanded(
            child: AppButton(title: 'Cancel', variant: ButtonVariant.outline, onPressed: () => Navigator.of(context).pop(), disabled: saving.value),
          ),
          Expanded(
            child: AppButton(title: saving.value ? 'Saving...' : 'Save Settings', onPressed: save, loading: saving.value),
          ),
        ],
      ),
      children: [
        for (var idx = 0; idx < accounts.value.length; idx++)
          () {
            final acc = accounts.value[idx];
            final validUpi = isValidUpiId(acc.upiId);
            return AppCard(
              key: ValueKey(acc.id.isNotEmpty ? acc.id : '$idx'),
              borderColor: idx == 0 ? Palette.blue[500] : c.border,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: Spacing.sm,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    spacing: Spacing.sm,
                    children: [
                      Expanded(
                        child: Row(
                          spacing: Spacing.xs,
                          children: [
                            AppBadge(label: idx == 0 ? 'Primary QR #1' : 'Backup QR #${idx + 1}', tone: idx == 0 ? BadgeTone.primary : BadgeTone.warning),
                            Flexible(
                              child: AppText(
                                acc.label.isNotEmpty ? acc.label : 'Account ${idx + 1}',
                                variant: TextVariant.subheading,
                                fontWeight: FontWeight.w700,
                                maxLines: 1,
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (accounts.value.length > 1)
                        AppIconButton(
                          label: 'Remove UPI account',
                          size: 32,
                          onPressed: () => remove(idx),
                          icon: Icon(LucideIcons.trash2, size: 15, color: c.destructive),
                        ),
                    ],
                  ),
                  AppInput(
                    label: 'Account Label *',
                    placeholder: 'e.g. Primary Account (PhonePe / YBL)',
                    value: acc.label,
                    onChanged: (v) => update(idx, _with(acc, label: v)),
                  ),
                  AppInput(
                    label: 'UPI ID (VPA) *',
                    placeholder: 'e.g. name@okhdfcbank',
                    value: acc.upiId,
                    onChanged: (v) => update(idx, _with(acc, upiId: v)),
                  ),
                  Row(
                    spacing: Spacing.sm,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: AppInput(
                          label: 'Phone Number *',
                          placeholder: '10-digit phone',
                          keyboardType: TextInputType.phone,
                          value: acc.phone,
                          onChanged: (v) => update(idx, _with(acc, phone: v)),
                        ),
                      ),
                      Expanded(
                        child: AppInput(
                          label: 'Payee Name',
                          placeholder: 'SVR Tuition',
                          value: acc.merchantName,
                          onChanged: (v) => update(idx, _with(acc, merchantName: v)),
                        ),
                      ),
                    ],
                  ),
                  if (validUpi)
                    Container(
                      margin: const EdgeInsets.only(top: Spacing.sm),
                      padding: const EdgeInsets.all(Spacing.sm),
                      decoration: BoxDecoration(color: const Color(0x08000000), borderRadius: BorderRadius.circular(Radii.md)),
                      child: Column(
                        spacing: 6,
                        children: [
                          AppText(
                            'LIVE QR PREVIEW FOR ${acc.label.toUpperCase()}:',
                            variant: TextVariant.caption,
                            tone: TextTone.muted,
                            fontWeight: FontWeight.w600,
                            textAlign: TextAlign.center,
                          ),
                          Container(
                            padding: const EdgeInsets.all(Spacing.sm),
                            decoration: BoxDecoration(
                              color: Palette.white,
                              borderRadius: BorderRadius.circular(Radii.lg),
                              border: Border.all(color: const Color(0x15000000)),
                            ),
                            child: RepaintBoundary(
                              child: QrImageView(
                                data: generateUPILink(
                                  const PaymentDetails(amount: 1500, studentId: 'preview', studentName: 'Student', description: 'Tuition Fee'),
                                  acc,
                                ),
                                size: 110,
                                backgroundColor: Palette.white,
                                eyeStyle: const QrEyeStyle(eyeShape: QrEyeShape.square, color: Color(0xff0f172a)),
                                dataModuleStyle: const QrDataModuleStyle(dataModuleShape: QrDataModuleShape.square, color: Color(0xff0f172a)),
                              ),
                            ),
                          ),
                          AppText(
                            'Scans directly to: ${acc.upiId} (${acc.merchantName})',
                            variant: TextVariant.caption,
                            tone: TextTone.muted,
                            fontSize: 11,
                            textAlign: TextAlign.center,
                          ),
                        ],
                      ),
                    )
                  else
                    const AppText(
                      'Enter a valid UPI ID (e.g. name@okhdfcbank) to preview its QR code',
                      variant: TextVariant.caption,
                      tone: TextTone.muted,
                      style: TextStyle(fontStyle: FontStyle.italic),
                    ),
                ],
              ),
            );
          }(),
        if (accounts.value.length < 3)
          AppButton(
            title: '+ Add Another UPI ID & QR',
            variant: ButtonVariant.outline,
            onPressed: add,
            icon: Icon(LucideIcons.plus, size: 15, color: c.foreground),
          ),
      ],
    );
  }
}
