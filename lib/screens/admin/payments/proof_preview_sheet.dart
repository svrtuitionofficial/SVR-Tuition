import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../core/api.dart';
import '../../../lib/date_utils.dart' show formatRupees;
import '../../../lib/images.dart';
import '../../../lib/payment_status.dart';
import '../../../lib/upload.dart' show resolveStoredFileUrl;
import '../../../models/payment.dart';
import '../../../theme/theme.dart';
import '../../../ui/ui.dart';
import 'payments_common.dart';

typedef VerifyFn = Future<bool> Function(Payment p, String newStatus);

/// "Payment Screenshot" sheet with Verify / Reject actions. Closes itself after a successful verify.
Future<void> showProofPreviewSheet(BuildContext context, {required String url, required String studentName, required int amount, required Payment payment, required VerifyFn verify}) =>
    showAppSheet<void>(
      context,
      title: 'Payment Screenshot',
      subtitle: '$studentName · ${formatRupees(amount)}',
      scroll: false,
      builder: (_) => _ProofSheet(url: url, payment: payment, verify: verify),
    );

class _ProofSheet extends HookConsumerWidget {
  final String url;
  final Payment payment;
  final VerifyFn verify;
  const _ProofSheet({required this.url, required this.payment, required this.verify});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final verifying = useState(false);
    // Proofs live in the private payment-proofs bucket (or behind /api/files tokens): mint a viewable URL on open.
    final src = useState<({String? uri, String? error})?>(null);
    useEffect(() {
      src.value = null;
      if (url.isEmpty) return null;
      var active = true;
      resolveStoredFileUrl(url)
          .then((uri) {
            if (active) src.value = (uri: uri, error: null);
          })
          .catchError((Object e) {
            if (active) src.value = (uri: null, error: errorMessage(e, 'Could not load screenshot'));
          });
      return () => active = false;
    }, [url]);

    Future<void> run(String status) async {
      verifying.value = true;
      final ok = await verify(payment, status);
      verifying.value = false;
      if (ok && context.mounted) Navigator.of(context).pop();
    }

    return SheetForm(
      busy: verifying.value,
      footer: Row(
        spacing: Spacing.sm,
        children: [
          Expanded(
            child: AppButton(title: 'Close', variant: ButtonVariant.outline, onPressed: verifying.value ? null : () => Navigator.of(context).pop()),
          ),
          if (normalizePaymentStatus(rawStatus(payment)) != 'paid') ...[
            Expanded(
              child: AppButton(title: 'Reject', variant: ButtonVariant.destructive, onPressed: () => run('failed'), loading: verifying.value, disabled: verifying.value),
            ),
            Expanded(
              flex: 2,
              child: AppButton(
                title: verifying.value ? 'Verifying...' : 'Verify & Mark Paid',
                onPressed: () => run('paid'),
                loading: verifying.value,
                disabled: verifying.value,
                icon: const Icon(LucideIcons.badgeCheck, size: 16, color: Palette.white),
                color: Palette.green[600],
              ),
            ),
          ],
        ],
      ),
      children: [
        if (url.isNotEmpty)
          Container(
            padding: const EdgeInsets.all(Spacing.sm),
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(color: const Color(0x10000000), borderRadius: BorderRadius.circular(Radii.lg)),
            alignment: Alignment.center,
            child: src.value?.uri != null
                ? ClipRRect(
                    borderRadius: BorderRadius.circular(Radii.md),
                    child: CachedNetworkImage(
                      imageUrl: src.value!.uri!,
                      // Signed URL differs on every open; the object path is the stable disk-cache key.
                      cacheKey: url,
                      width: double.infinity,
                      // Keep the preview inside a 320×568 sheet; decode at display size, not the upload's 12 MP.
                      height: MediaQuery.sizeOf(context).height * 0.5 < 380 ? MediaQuery.sizeOf(context).height * 0.5 : 380,
                      memCacheWidth: cacheWidthFor(context, MediaQuery.sizeOf(context).width),
                      fadeInDuration: imageFade(),
                      fit: BoxFit.contain,
                      errorWidget: (_, _, _) => const AppText('Could not load screenshot', variant: TextVariant.small, tone: TextTone.destructive),
                    ),
                  )
                : src.value?.error != null
                ? AppText(src.value!.error!, variant: TextVariant.small, tone: TextTone.destructive)
                : Padding(
                    padding: const EdgeInsets.all(Spacing.lg),
                    child: CircularProgressIndicator(color: c.primary),
                  ),
          ),
      ],
    );
  }
}
