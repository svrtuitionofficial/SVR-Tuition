import 'dart:io';

import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import '../lib/device_profile.dart';
import '../lib/haptics.dart';
import '../models/profile.dart';
import '../navigation/role_nav.dart';
import '../theme/theme.dart';
import '../ui/motion.dart';
import 'app_header.dart';

/// Bottom-tab shell for one role (RN `createBottomTabNavigator` + AppHeader). Tab bodies are kept alive
/// (IndexedStack) so switching tabs never refetches or loses scroll position.
class RoleShell extends ConsumerWidget {
  final UserRole role;
  final StatefulNavigationShell navigationShell;
  const RoleShell({super.key, required this.role, required this.navigationShell});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final theme = roleTheme[role]!;
    final tabs = roleTabs[role]!;
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    final inset = bottomInset > (Platform.isAndroid ? 6 : 20) ? bottomInset : (Platform.isAndroid ? 6.0 : 20.0);
    final keyboardOpen = MediaQuery.viewInsetsOf(context).bottom > 0;
    final shadows = ref.watch(perfProvider.select((p) => p.shadows));
    return Scaffold(
      backgroundColor: c.background,
      appBar: AppHeader(role: role),
      body: navigationShell,
      bottomNavigationBar: keyboardOpen
          ? null
          // Own layer: tab bounce / pill animation never repaints the page above it.
          : RepaintBoundary(
              child: Container(
                // min, not fixed: at 1.6x text the label row grows instead of overflowing the bar.
                constraints: BoxConstraints(minHeight: (Platform.isAndroid ? 58 : 56) + inset),
                padding: EdgeInsets.only(top: 4, bottom: inset, left: 4, right: 4),
                decoration: BoxDecoration(
                  color: c.tabBar,
                  border: Border(top: BorderSide(color: c.border, width: 0.5)),
                  boxShadow: shadows ? const [BoxShadow(color: Color(0x0a0f172a), blurRadius: 8, offset: Offset(0, -4))] : null,
                ),
                child: Row(
                  children: [
                    for (var i = 0; i < tabs.length; i++)
                      Expanded(
                        child: _AnimatedTabButton(
                          tab: tabs[i],
                          selected: navigationShell.currentIndex == i,
                          pill: theme.soft,
                          bar: theme.primary,
                          active: theme.primary,
                          inactive: c.mutedForeground,
                          onTap: () {
                            haptics.lightClick();
                            navigationShell.goBranch(i, initialLocation: i == navigationShell.currentIndex);
                          },
                        ),
                      ),
                  ],
                ),
              ),
            ),
    );
  }
}

/// High-performance animated tab button: spring bounce, pill expansion & tactile feedback.
class _AnimatedTabButton extends StatefulWidget {
  final RoleTab tab;
  final bool selected;
  final Color pill, bar, active, inactive;
  final VoidCallback onTap;
  const _AnimatedTabButton({required this.tab, required this.selected, required this.pill, required this.bar, required this.active, required this.inactive, required this.onTap});

  @override
  State<_AnimatedTabButton> createState() => _AnimatedTabButtonState();
}

class _AnimatedTabButtonState extends State<_AnimatedTabButton> with TickerProviderStateMixin {
  late final AnimationController _active = AnimationController(vsync: this, duration: Duration(milliseconds: ms(220)), value: widget.selected ? 1 : 0);
  late final AnimationController _press = AnimationController(vsync: this, duration: const Duration(milliseconds: 120), lowerBound: 0.94, upperBound: 1, value: 1);
  late final AnimationController _bounce = AnimationController(vsync: this, duration: const Duration(milliseconds: 260), value: 0);

  @override
  void didUpdateWidget(covariant _AnimatedTabButton old) {
    super.didUpdateWidget(old);
    if (old.selected != widget.selected) {
      if (prefersReducedMotion || perfBudget.motionScale == 0) {
        _active.value = widget.selected ? 1 : 0;
        return;
      }
      widget.selected ? _active.forward() : _active.reverse();
      if (widget.selected) _bounce.forward(from: 0);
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
    final color = widget.selected ? widget.active : widget.inactive;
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
              final a = Curves.easeOut.transform(_active.value);
              final bounce = 1 + 0.12 * (1 - (2 * _bounce.value - 1).abs()); // 1 → 1.12 → 1
              return Transform.scale(
                scale: _press.value,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    Positioned.fill(
                      child: Opacity(
                        opacity: a,
                        child: Transform.scale(
                          scale: 0.88 + 0.12 * a,
                          child: DecoratedBox(decoration: BoxDecoration(color: widget.pill, borderRadius: BorderRadius.circular(16))),
                        ),
                      ),
                    ),
                    Positioned(
                      top: 0,
                      child: Opacity(
                        opacity: a,
                        child: Transform.scale(
                          scaleX: a,
                          child: Container(width: 32, height: 2.5, decoration: BoxDecoration(color: widget.bar, borderRadius: BorderRadius.circular(2))),
                        ),
                      ),
                    ),
                    Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Transform.scale(scale: widget.selected ? bounce : 1, child: Icon(widget.tab.icon, size: 24, color: color)),
                        Padding(
                          padding: EdgeInsets.only(top: 2, bottom: Platform.isAndroid ? 4 : 0),
                          child: Text(widget.tab.label, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: color)),
                        ),
                      ],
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
    title: Text(title, style: TextStyle(fontWeight: FontWeight.w700, fontSize: 17, color: c.foreground)),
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
