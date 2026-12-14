import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../auth/admin_scope.dart';
import '../lib/device_profile.dart';
import '../lib/haptics.dart';
import '../models/profile.dart';
import '../navigation/role_nav.dart';
import '../theme/theme.dart';
import '../ui/motion.dart';
import 'app_header.dart';
import 'shell_lifecycle.dart';

/// Bottom-tab shell for one role (RN `createBottomTabNavigator` + AppHeader). Tab bodies are kept alive
/// (IndexedStack) so switching tabs never refetches or loses scroll position.
class RoleShell extends ConsumerWidget {
  final UserRole role;
  final StatefulNavigationShell navigationShell;
  const RoleShell({super.key, required this.role, required this.navigationShell});

  @override
  Widget build(BuildContext context, WidgetRef ref) => ShellLifecycle(role: role, child: _shell(context, ref));

  Widget _shell(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final isDark = ref.watch(isDarkProvider);
    final theme = roleTheme[role] ?? roleTheme[UserRole.student]!;
    final allTabs = roleTabs[role] ?? roleTabs[UserRole.student]!;
    // Sub-admins (admin_scopes) only get the tabs of their workspace areas; branch indices stay the router's.
    final scope = role == UserRole.admin ? ref.watch(adminScopeProvider) : null;
    final branches = [for (var i = 0; i < allTabs.length; i++) if (adminCanOpen(scope, allTabs[i].path)) i];
    final tabs = [for (final i in branches) allTabs[i]];
    final current = branches.indexOf(navigationShell.currentIndex);
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    final inset = bottomInset > (Platform.isAndroid ? 6 : 20) ? bottomInset : (Platform.isAndroid ? 6.0 : 20.0);
    final shadows = ref.watch(perfProvider.select((p) => p.shadows));
    final instant = prefersReducedMotion || perfBudget.motionScale == 0;

    void selectTab(int i) {
      haptics.lightClick();
      final branch = branches[i];
      navigationShell.goBranch(branch, initialLocation: branch == navigationShell.currentIndex);
    }

    // Material adaptive pattern: a landscape window >= 600dp wide (phone on its side, tablet landscape,
    // split-screen) gets a side rail. A bottom bar there would eat ~70dp of a ~360dp-tall window.
    // Portrait (every phone, tablet portrait) keeps the bottom bar unchanged.
    final size = MediaQuery.sizeOf(context);
    if (size.width >= 600 && size.width > size.height) {
      return Scaffold(
        backgroundColor: c.background,
        appBar: AppHeader(role: role),
        body: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            RepaintBoundary(
              child: Container(
                width: 88,
                decoration: BoxDecoration(
                  color: c.tabBar,
                  border: Border(right: BorderSide(color: isDark ? c.border.withValues(alpha: 0.5) : c.border.withValues(alpha: 0.8), width: 0.75)),
                ),
                // Left inset only: the notch / camera cut-out sits on this side in landscape.
                child: SafeArea(
                  right: false,
                  top: false,
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.symmetric(vertical: Spacing.sm),
                    child: Column(
                      children: [
                        for (var i = 0; i < tabs.length; i++)
                          SizedBox(
                            height: 64,
                            child: _AnimatedTabButton(
                              tab: tabs[i],
                              selected: current == i,
                              theme: theme,
                              isDark: isDark,
                              shadows: shadows,
                              active: theme.primary,
                              inactive: c.mutedForeground,
                              onTap: () => selectTab(i),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            // The rail already sits clear of the left cut-out; don't inset the page a second time.
            Expanded(child: MediaQuery.removePadding(context: context, removeLeft: true, child: navigationShell)),
          ],
        ),
      );
    }

    return Scaffold(
      backgroundColor: c.background,
      appBar: AppHeader(role: role),
      body: navigationShell,
      // Only this wrapper depends on the keyboard inset (it changes every frame of the keyboard animation);
      // reading it here rebuilt the whole shell and header on each of those frames.
      bottomNavigationBar: _HideOnKeyboard(
        // Own layer: tab bounce / pill animation never repaints the page above it.
        child: RepaintBoundary(
          child: Container(
            // min, not fixed: at 1.6x text the label row grows instead of overflowing the bar.
            constraints: BoxConstraints(minHeight: (Platform.isAndroid ? 62 : 60) + inset),
            decoration: BoxDecoration(
              color: c.tabBar,
              border: Border(top: BorderSide(color: isDark ? c.border.withValues(alpha: 0.5) : c.border.withValues(alpha: 0.8), width: 0.75)),
              boxShadow: shadows
                  ? [
                      BoxShadow(
                        color: (isDark ? Colors.black : const Color(0xff0f172a)).withValues(alpha: isDark ? 0.38 : 0.06),
                        blurRadius: 18,
                        offset: const Offset(0, -4),
                      ),
                      BoxShadow(
                        color: theme.primary.withValues(alpha: isDark ? 0.14 : 0.05),
                        blurRadius: 24,
                        offset: const Offset(0, -6),
                      ),
                    ]
                  : null,
            ),
            child: Stack(
              children: [
                // Top luminous gliding capsule indicator
                Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  height: 3.5,
                  child: FractionallySizedBox(
                    alignment: Alignment.topLeft,
                    widthFactor: 1.0,
                    child: AnimatedAlign(
                      duration: Duration(milliseconds: instant ? 0 : ms(300)),
                      curve: fluidCurve,
                      alignment: Alignment(tabs.length <= 1 || current < 0 ? 0.0 : -1.0 + (current / (tabs.length - 1)) * 2.0, -1.0),
                      child: FractionallySizedBox(
                        widthFactor: 1.0 / (tabs.isEmpty ? 1 : tabs.length),
                        child: Center(
                          child: Container(
                            width: 34,
                            height: 3.2,
                            decoration: BoxDecoration(
                              gradient: LinearGradient(colors: theme.gradient),
                              borderRadius: BorderRadius.circular(3),
                              boxShadow: shadows
                                  ? [
                                      BoxShadow(
                                        color: theme.primary.withValues(alpha: isDark ? 0.75 : 0.5),
                                        blurRadius: 6,
                                        offset: const Offset(0, 1),
                                      ),
                                    ]
                                  : null,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),

                // Tab buttons row
                Padding(
                  padding: EdgeInsets.only(top: 6, bottom: inset, left: 4, right: 4),
                  child: Row(
                    children: [
                      for (var i = 0; i < tabs.length; i++)
                        Expanded(
                          child: _AnimatedTabButton(
                            tab: tabs[i],
                            selected: current == i,
                            theme: theme,
                            isDark: isDark,
                            shadows: shadows,
                            active: theme.primary,
                            inactive: c.mutedForeground,
                            onTap: () => selectTab(i),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _HideOnKeyboard extends StatelessWidget {
  final Widget child;
  const _HideOnKeyboard({required this.child});

  @override
  Widget build(BuildContext context) => MediaQuery.viewInsetsOf(context).bottom > 0 ? const SizedBox.shrink() : child;
}

/// High-performance animated tab button: spring bounce, luminous pill expansion & tactile feedback.
class _AnimatedTabButton extends StatefulWidget {
  final RoleTab tab;
  final bool selected;
  final RoleTheme theme;
  final Color active, inactive;
  final bool isDark, shadows;
  final VoidCallback onTap;

  const _AnimatedTabButton({
    required this.tab,
    required this.selected,
    required this.theme,
    required this.active,
    required this.inactive,
    required this.isDark,
    required this.shadows,
    required this.onTap,
  });

  @override
  State<_AnimatedTabButton> createState() => _AnimatedTabButtonState();
}

class _AnimatedTabButtonState extends State<_AnimatedTabButton> with TickerProviderStateMixin {
  late final AnimationController _active = AnimationController(
    vsync: this,
    duration: Duration(milliseconds: ms(240)),
    value: widget.selected ? 1 : 0,
  );
  late final AnimationController _press = AnimationController(vsync: this, duration: const Duration(milliseconds: 100), lowerBound: 0.92, upperBound: 1.0, value: 1.0);
  late final AnimationController _bounce = AnimationController(
    vsync: this,
    duration: Duration(milliseconds: ms(340)),
    value: 0,
  );

  @override
  void didUpdateWidget(covariant _AnimatedTabButton old) {
    super.didUpdateWidget(old);
    if (old.selected != widget.selected) {
      if (prefersReducedMotion || perfBudget.motionScale == 0) {
        _active.value = widget.selected ? 1 : 0;
        return;
      }
      if (widget.selected) {
        _active.forward();
        _bounce.forward(from: 0);
      } else {
        _active.reverse();
      }
    }
  }

  @override
  void dispose() {
    _active.dispose();
    _press.dispose();
    _bounce.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: widget.selected,
      label: widget.tab.label,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (_) => prefersReducedMotion || perfBudget.motionScale == 0 ? null : _press.reverse(),
        onTapUp: (_) => _press.forward(),
        onTapCancel: () => _press.forward(),
        onTap: widget.onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 2),
          child: AnimatedBuilder(
            animation: Listenable.merge([_active, _press, _bounce]),
            builder: (context, _) {
              final a = Curves.easeOutCubic.transform(_active.value);
              final t = _bounce.value;
              final bounce = widget.selected ? (1.0 + 0.18 * math.sin(t * math.pi) * (1.0 - 0.4 * t)) : 1.0;
              final activeColor = widget.active;
              final inactiveColor = widget.inactive;
              final currentColor = Color.lerp(inactiveColor, activeColor, a)!;

              return Transform.scale(
                scale: _press.value,
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // Glowing pill capsule around icon
                    Container(
                      width: 48,
                      height: 32,
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [
                            widget.theme.primary.withValues(alpha: widget.isDark ? 0.22 * a : 0.12 * a),
                            widget.theme.gradient.last.withValues(alpha: widget.isDark ? 0.14 * a : 0.06 * a),
                          ],
                        ),
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: widget.theme.primary.withValues(alpha: widget.isDark ? 0.28 * a : 0.16 * a), width: 1),
                        boxShadow: (widget.shadows && a > 0.05)
                            ? [
                                BoxShadow(
                                  color: widget.theme.primary.withValues(alpha: widget.isDark ? 0.25 * a : 0.12 * a),
                                  blurRadius: 8,
                                  offset: const Offset(0, 2),
                                ),
                              ]
                            : null,
                      ),
                      child: Center(
                        child: Transform.translate(
                          offset: Offset(0, -1.0 * a),
                          child: Transform.scale(
                            scale: bounce,
                            child: Icon(widget.tab.icon, size: 22, color: currentColor),
                          ),
                        ),
                      ),
                    ),
                    // Label with subtle elevation & font weight transition
                    Padding(
                      padding: EdgeInsets.only(top: 3, bottom: Platform.isAndroid ? 3 : 0),
                      child: Text(
                        widget.tab.label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 11, fontWeight: a > 0.5 ? FontWeight.w700 : FontWeight.w500, color: currentColor, letterSpacing: -0.15),
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

/// Stack-screen chrome (RN native-stack header): card background, no shadow, bold 17pt title, minimal back.
PreferredSizeWidget stackAppBar(BuildContext context, WidgetRef ref, String title, {List<Widget>? actions, Widget? bottom, bool centerTitle = false}) {
  final c = ref.watch(colorsProvider);
  return AppBar(
    title: Text(
      title,
      style: TextStyle(fontWeight: FontWeight.w700, fontSize: 17, color: c.foreground),
    ),
    backgroundColor: c.card,
    surfaceTintColor: Colors.transparent,
    elevation: 0,
    scrolledUnderElevation: 0,
    centerTitle: centerTitle,
    foregroundColor: c.foreground,
    actions: actions,
    leading: context.canPop() ? BackButton(color: c.foreground, onPressed: () => context.pop()) : null,
    bottom: bottom == null ? null : PreferredSize(preferredSize: const Size.fromHeight(48), child: bottom),
  );
}
