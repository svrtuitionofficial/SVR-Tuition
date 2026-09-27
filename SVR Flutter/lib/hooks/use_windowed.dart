import 'package:flutter_hooks/flutter_hooks.dart';

import '../lib/device_tier.dart';

class Windowed<T> {
  final List<T> visible;
  final int remaining;
  final int pageSize;
  final void Function() showMore;
  const Windowed({required this.visible, required this.remaining, required this.pageSize, required this.showMore});
}

/// Render a long list in pages inside an existing scroll/card layout. Caps mounted rows on 2-3 GB phones;
/// resets when the list changes (search / filter). `items` must be referentially stable between renders
/// (useMemoized) or the window resets every render. Page size follows the device tier (20 / 40 / 60).
/// Pass [resetKeys] when `items` is rebuilt by in-place edits (attendance toggle, marks entry) so the
/// window only collapses on a real filter change, not on every row edit.
/// ponytail: paging, not recycling. If a list here routinely passes ~500 rows, move the screen to a ListView.builder.
Windowed<T> useWindowed<T>(List<T> items, {int? pageSize, List<Object?>? resetKeys}) {
  final size = pageSize ?? listPageSize;
  final count = useState(size);
  useEffect(() {
    count.value = size;
    return null;
  }, [...(resetKeys ?? [items]), size]);
  return Windowed<T>(
    visible: items.length > count.value ? items.sublist(0, count.value) : items,
    remaining: (items.length - count.value).clamp(0, items.length),
    pageSize: size,
    showMore: () => count.value += size,
  );
}
