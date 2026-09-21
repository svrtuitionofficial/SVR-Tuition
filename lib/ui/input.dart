import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../theme/theme.dart';
import 'text.dart';

/// Field label with the red required asterisk (shared by Input / Select / DateField).
class FieldLabel extends ConsumerWidget {
  final String label;
  final bool required;
  const FieldLabel(this.label, {super.key, this.required = false});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: kMaxFontScale,
      child: Text.rich(TextSpan(
        text: label,
        style: textStyleFor(TextVariant.label, c),
        children: [if (required) TextSpan(text: ' *', style: textStyleFor(TextVariant.body, c, TextTone.destructive))],
      )),
    );
  }
}

/// Error or hint line below a field.
class FieldMessage extends StatelessWidget {
  final String? error;
  final String? hint;
  const FieldMessage({super.key, this.error, this.hint});

  @override
  Widget build(BuildContext context) {
    if (error != null) return AppText(error!, variant: TextVariant.small, tone: TextTone.destructive);
    if (hint != null) return AppText(hint!, variant: TextVariant.small, tone: TextTone.muted);
    return const SizedBox.shrink();
  }
}

class AppInput extends HookConsumerWidget {
  final String? label;
  final TextEditingController? controller;
  final String? value;
  final ValueChanged<String>? onChanged;
  final String? error;
  final String? hint;
  final String? placeholder;
  final Widget? left;
  final Widget? right;
  final bool required;
  final bool obscure;
  final bool multiline;
  final int? minLines;
  final int? maxLines;
  final TextInputType? keyboardType;
  final TextInputAction? textInputAction;
  final bool enabled;
  final bool autofocus;
  final FocusNode? focusNode;
  final VoidCallback? onSubmitted;
  final TextCapitalization textCapitalization;
  final List<TextInputFormatter>? inputFormatters;
  final int? maxLength;
  final bool readOnly;
  final VoidCallback? onTap;
  final Iterable<String>? autofillHints;
  /// Bordered box override (e.g. pill radius).
  final BorderRadius? radius;
  /// RN `boxStyle={{ height: 40 }}` compact boxes. Default 48 (multiline 100).
  final double? minHeight;

  const AppInput({
    super.key,
    this.label,
    this.controller,
    this.value,
    this.onChanged,
    this.error,
    this.hint,
    this.placeholder,
    this.left,
    this.right,
    this.required = false,
    this.obscure = false,
    this.multiline = false,
    this.minLines,
    this.maxLines,
    this.keyboardType,
    this.textInputAction,
    this.enabled = true,
    this.autofocus = false,
    this.focusNode,
    this.onSubmitted,
    this.textCapitalization = TextCapitalization.none,
    this.inputFormatters,
    this.maxLength,
    this.readOnly = false,
    this.onTap,
    this.autofillHints,
    this.radius,
    this.minHeight,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = ref.watch(colorsProvider);
    final node = focusNode ?? useFocusNode();
    useListenable(node);
    final ctl = controller ?? useTextEditingController(text: value);
    // Uncontrolled path: keep the internal controller in sync with an externally changed `value`.
    useEffect(() {
      if (controller == null && value != null && ctl.text != value) {
        ctl.value = TextEditingValue(text: value!, selection: TextSelection.collapsed(offset: value!.length));
      }
      return null;
    }, [value]);
    final hidden = useState(obscure);
    final focused = node.hasFocus;
    final borderColor = error != null ? c.destructive : focused ? c.primary : c.inputBorder;
    final boxMin = minHeight ?? (multiline ? 100.0 : kTouchTarget);
    // Inner rows are box height minus the 1px borders; the 22px line box is centred in what is left.
    final innerMin = boxMin - 2;
    final vPad = multiline ? Spacing.md : ((innerMin - 22) / 2).clamp(0.0, double.infinity);

    Widget adorn(Widget w) => Container(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          constraints: BoxConstraints(minHeight: innerMin),
          alignment: Alignment.center,
          child: w,
        );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 6,
      children: [
        if (label != null) FieldLabel(label!, required: required),
        Container(
          constraints: BoxConstraints(minHeight: boxMin),
          padding: const EdgeInsets.symmetric(horizontal: Spacing.md),
          decoration: BoxDecoration(
            color: c.input,
            border: Border.all(color: borderColor),
            borderRadius: radius ?? BorderRadius.circular(Radii.lg),
          ),
          child: Row(
            crossAxisAlignment: multiline ? CrossAxisAlignment.start : CrossAxisAlignment.center,
            children: [
              if (left != null) adorn(left!),
              Expanded(
                child: MediaQuery.withClampedTextScaling(
                  maxScaleFactor: kMaxFontScale,
                  child: TextField(
                    controller: ctl,
                    focusNode: node,
                    onChanged: onChanged,
                    enabled: enabled,
                    readOnly: readOnly,
                    onTap: onTap,
                    autofocus: autofocus,
                    obscureText: hidden.value,
                    keyboardType: keyboardType ?? (multiline ? TextInputType.multiline : null),
                    textInputAction: textInputAction,
                    textCapitalization: textCapitalization,
                    inputFormatters: inputFormatters,
                    maxLength: maxLength,
                    autofillHints: autofillHints,
                    minLines: multiline ? (minLines ?? 3) : null,
                    maxLines: multiline ? maxLines : 1,
                    textAlignVertical: multiline ? TextAlignVertical.top : TextAlignVertical.center,
                    onSubmitted: onSubmitted == null ? null : (_) => onSubmitted!(),
                    cursorColor: c.primary,
                    style: TextStyle(fontSize: FontSizes.md, color: c.foreground, height: 22 / 16, leadingDistribution: TextLeadingDistribution.even),
                    decoration: InputDecoration(
                      isCollapsed: true,
                      border: InputBorder.none,
                      counterText: '',
                      hintText: placeholder,
                      hintStyle: TextStyle(fontSize: FontSizes.md, color: c.mutedForeground),
                      contentPadding: EdgeInsets.symmetric(vertical: vPad),
                    ),
                  ),
                ),
              ),
              if (obscure)
                Semantics(
                  button: true,
                  label: hidden.value ? 'Show password' : 'Hide password',
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => hidden.value = !hidden.value,
                    child: adorn(Icon(hidden.value ? LucideIcons.eye : LucideIcons.eyeOff, size: 20, color: c.mutedForeground)),
                  ),
                )
              else if (right != null)
                adorn(right!),
            ],
          ),
        ),
        if (error != null || hint != null) FieldMessage(error: error, hint: hint),
      ],
    );
  }
}
