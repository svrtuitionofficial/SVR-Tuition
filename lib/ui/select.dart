import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../lib/device_profile.dart';
import '../lib/device_tier.dart';
import '../theme/theme.dart';
import 'input.dart';
import 'sheet.dart';
import 'text.dart';

class SelectOption<V> {
  final V value;
  final String label;
  final String? description;
  const SelectOption({required this.value, required this.label, this.description});
}

/// Bordered field trigger shared by Select / DateField.
class FieldTrigger extends ConsumerWidget {
  final Widget child;
  final VoidCallback? onTap;
  final bool disabled;
  final bool error;
  final String? semanticsLabel;
  const FieldTrigger({super.key, required this.child, this.onTap, this.disabled = false, this.error = false, this.semanticsLabel});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    return Semantics(
      button: true,
      label: semanticsLabel,
      enabled: !disabled,
      child: Opacity(
        opacity: disabled ? 0.6 : 1,
        child: Material(
          color: c.input,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(Radii.lg), side: BorderSide(color: error ? c.destructive : c.inputBorder)),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: disabled ? null : onTap,
            child: Container(
              constraints: const BoxConstraints(minHeight: kTouchTarget),
              padding: const EdgeInsets.symmetric(horizontal: Spacing.md),
              child: child,
            ),
          ),
        ),
      ),
    );
  }
}

/// Native replacement for Radix Select: opens a bottom sheet list.
class AppSelect<V> extends ConsumerWidget {
  final String? label;
  final String placeholder;
  final V? value;
  final List<SelectOption<V>> options;
  final ValueChanged<V> onChanged;
  final String? error;
  final bool required;
  final bool searchable;
  final bool disabled;
  final String? hint;

  const AppSelect({
    super.key,
    this.label,
    this.placeholder = 'Select…',
    required this.value,
    required this.options,
    required this.onChanged,
    this.error,
    this.required = false,
    this.searchable = false,
    this.disabled = false,
    this.hint,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final selected = options.where((o) => o.value == value).firstOrNull;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 6,
      children: [
        if (label != null) FieldLabel(label!, required: required),
        FieldTrigger(
          disabled: disabled,
          error: error != null,
          semanticsLabel: label ?? placeholder,
          onTap: () async {
            final picked = await showAppSheet<_Picked<V>>(
              context,
              title: label ?? 'Select',
              scroll: false,
              maxHeightFraction: 0.75,
              builder: (_) => _SelectSheet<V>(options: options, value: value, searchable: searchable),
            );
            if (picked != null) onChanged(picked.value);
          },
          child: Row(
            spacing: Spacing.sm,
            children: [
              Expanded(child: AppText(selected?.label ?? placeholder, tone: selected != null ? TextTone.defaultTone : TextTone.muted, maxLines: 1)),
              Icon(LucideIcons.chevronDown, size: 18, color: c.mutedForeground),
            ],
          ),
        ),
        if (error != null || hint != null) FieldMessage(error: error, hint: hint),
      ],
    );
  }
}

/// Wrapper so a null-valued option can still be distinguished from "dismissed".
class _Picked<V> {
  final V value;
  const _Picked(this.value);
}

class _SelectSheet<V> extends HookConsumerWidget {
  final List<SelectOption<V>> options;
  final V? value;
  final bool searchable;
  const _SelectSheet({required this.options, required this.value, required this.searchable});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final q = useState('');
    final filtered = useMemoized(
      () => q.value.isEmpty ? options : options.where((o) => o.label.toLowerCase().contains(q.value.toLowerCase())).toList(),
      [q.value, options],
    );
    final maxH = (MediaQuery.sizeOf(context).height * 0.55).roundToDouble();
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: Spacing.md,
      children: [
        if (searchable)
          AppInput(placeholder: 'Search…', value: q.value, onChanged: (v) => q.value = v, autofocus: true, left: Icon(LucideIcons.search, size: 18, color: c.mutedForeground)),
        Flexible(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: maxH),
            child: filtered.isEmpty
                ? Padding(padding: const EdgeInsets.all(Spacing.lg), child: AppText('No options', tone: TextTone.muted, textAlign: TextAlign.center))
                : ListView.builder(
                    shrinkWrap: true,
                    // Fed unbounded option lists (every student on the linking screen): do not keep scrolled rows alive.
                    addAutomaticKeepAlives: false,
                    keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                    scrollCacheExtent: ScrollCacheExtent.pixels(listCacheExtent),
                    itemCount: filtered.length,
                    itemBuilder: (_, i) {
                      final item = filtered[i];
                      final active = item.value == value;
                      return Material(
                        color: active ? c.secondary : Colors.transparent,
                        borderRadius: BorderRadius.circular(Radii.md),
                        clipBehavior: Clip.antiAlias,
                        child: InkWell(
                          onTap: () => Navigator.of(context).pop(_Picked<V>(item.value)),
                          highlightColor: c.muted,
                          child: Container(
                            constraints: const BoxConstraints(minHeight: kTouchTarget + 4),
                            padding: const EdgeInsets.symmetric(horizontal: Spacing.md),
                            child: Row(
                              spacing: Spacing.md,
                              children: [
                                Expanded(
                                  child: Column(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      AppText(item.label, variant: active ? TextVariant.label : TextVariant.body),
                                      if (item.description != null) AppText(item.description!, variant: TextVariant.small, tone: TextTone.muted),
                                    ],
                                  ),
                                ),
                                if (active) Icon(LucideIcons.check, size: 18, color: c.primary),
                              ],
                            ),
                          ),
                        ),
                      );
                    },
                  ),
          ),
        ),
      ],
    );
  }
}

class SegmentOption<V> {
  final V value;
  final String label;
  final int? count;
  const SegmentOption({required this.value, required this.label, this.count});
}

/// Horizontal segmented control (replaces Radix Tabs triggers / pill filters).
class Segmented<V> extends ConsumerWidget {
  final V value;
  final List<SegmentOption<V>> options;
  final ValueChanged<V> onChanged;
  final bool scrollable;
  const Segmented({super.key, required this.value, required this.options, required this.onChanged, this.scrollable = false});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final shadows = ref.watch(perfProvider.select((p) => p.shadows));
    final items = [
      for (final o in options)
        () {
          final active = o.value == value;
          final item = Semantics(
            selected: active,
            button: true,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => onChanged(o.value),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 160),
                constraints: const BoxConstraints(minHeight: 40),
                padding: const EdgeInsets.symmetric(horizontal: Spacing.md),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: active ? c.card : Colors.transparent,
                  borderRadius: BorderRadius.circular(Radii.md),
                  boxShadow: active && shadows ? const [BoxShadow(color: Color(0x14000000), blurRadius: 4)] : null,
                ),
                child: AppText('${o.label}${o.count != null ? ' (${o.count})' : ''}', variant: TextVariant.label, tone: active ? TextTone.defaultTone : TextTone.muted, maxLines: 1),
              ),
            ),
          );
          return scrollable ? item : Expanded(child: item);
        }(),
    ];
    final content = Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(color: c.muted, borderRadius: BorderRadius.circular(Radii.lg)),
      child: Row(mainAxisSize: scrollable ? MainAxisSize.min : MainAxisSize.max, spacing: 4, children: items),
    );
    if (!scrollable) return content;
    return SingleChildScrollView(scrollDirection: Axis.horizontal, child: content);
  }
}
