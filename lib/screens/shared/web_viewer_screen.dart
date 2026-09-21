import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:webview_flutter/webview_flutter.dart';

import '../../core/api.dart';
import '../../lib/files.dart';
import '../../lib/safe_url.dart';
import '../../lib/share.dart';
import '../../shell/role_shell.dart';
import '../../theme/theme.dart';
import '../../ui/ui.dart';

final _invalidLink = Exception('This link is invalid or unsupported.');

/// Replaces `<iframe>` previews (Drive preview pages, signed URLs).
class WebViewerScreen extends HookConsumerWidget {
  final String url;
  final String? title;
  /// Resolve a backend `/api/files/*` redirect chain (Bearer auth) before loading.
  final bool resolve;
  const WebViewerScreen({super.key, required this.url, this.title, this.resolve = false});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final finalUrl = useState<String?>(null);
    final error = useState<Object?>(null);
    final loading = useState(true);
    final pageLoading = useState(true);
    final canGoBack = useState(false);
    final controller = useState<WebViewController?>(null);

    Future<String> load() async {
      if (url.trim().isEmpty) throw _invalidLink;
      final safe = safeWebUrl(resolve ? await resolveFileUrl(url.trim()) : url);
      if (safe == null) throw _invalidLink;
      return safe;
    }

    Future<void> run() async {
      loading.value = true;
      error.value = null;
      try {
        final u = await load();
        if (!context.mounted) return;
        finalUrl.value = u;
      } catch (e) {
        if (!context.mounted) return;
        error.value = e;
      } finally {
        if (context.mounted) loading.value = false;
      }
    }

    useEffect(() {
      run();
      return null;
    }, [url, resolve]);

    useEffect(() {
      final u = finalUrl.value;
      if (u == null) return null;
      final ctl = WebViewController()
        ..setJavaScriptMode(JavaScriptMode.unrestricted)
        ..setBackgroundColor(c.background);
      ctl.setNavigationDelegate(NavigationDelegate(
        onNavigationRequest: (req) => req.url == 'about:blank' || safeWebUrl(req.url) != null ? NavigationDecision.navigate : NavigationDecision.prevent,
        onPageStarted: (_) => pageLoading.value = true,
        onPageFinished: (_) async {
          pageLoading.value = false;
          canGoBack.value = await ctl.canGoBack();
        },
        onWebResourceError: (e) {
          if (e.isForMainFrame ?? true) error.value = Exception('The document could not be loaded.');
        },
      ));
      ctl.loadRequest(Uri.parse(u));
      controller.value = ctl;
      return null;
    }, [finalUrl.value]);

    final appBar = stackAppBar(context, ref, title ?? 'Document', actions: [
      if (finalUrl.value != null)
        AppIconButton(
          label: 'Share link',
          onPressed: () => shareText(finalUrl.value!, title),
          icon: Icon(LucideIcons.share2, size: 20, color: c.foreground),
        ),
    ]);

    Widget body;
    if (loading.value && finalUrl.value == null) {
      body = const LoadingState(label: 'Opening document…');
    } else if (error.value != null || finalUrl.value == null || controller.value == null) {
      body = Padding(
        padding: const EdgeInsets.all(Spacing.lg),
        child: ErrorState(error: error.value, title: 'Unable to open document', onRetry: identical(error.value, _invalidLink) ? null : run),
      );
    } else {
      body = Column(
        children: [
          Container(
            padding: const EdgeInsets.only(left: Spacing.md),
            decoration: BoxDecoration(color: c.card, border: Border(bottom: BorderSide(color: c.border, width: 1 / MediaQuery.devicePixelRatioOf(context)))),
            child: Row(
              spacing: Spacing.sm,
              children: [
                Expanded(child: AppText(finalUrl.value!, variant: TextVariant.small, tone: TextTone.muted, maxLines: 1)),
                AppButton(size: ButtonSize.sm, variant: ButtonVariant.ghost, title: 'Open', icon: Icon(LucideIcons.externalLink, size: 14, color: c.primary), onPressed: () => openExternal(finalUrl.value, context: context)),
              ],
            ),
          ),
          Expanded(
            child: Stack(
              children: [
                WebViewWidget(controller: controller.value!),
                if (pageLoading.value) ColoredBox(color: c.background, child: const Center(child: LoadingState())),
              ],
            ),
          ),
        ],
      );
    }

    // Android hardware back: step through WebView history before popping the route.
    return PopScope(
      canPop: !canGoBack.value,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        final ctl = controller.value;
        if (ctl != null && await ctl.canGoBack()) {
          await ctl.goBack();
        } else {
          canGoBack.value = false;
        }
      },
      // Bottom safe area: the web view sits above the home indicator / gesture bar on tablets and iPhones.
      child: Scaffold(appBar: appBar, body: ColoredBox(color: c.background, child: SafeArea(top: false, child: body))),
    );
  }
}
