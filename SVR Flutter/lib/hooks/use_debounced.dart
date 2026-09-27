import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_hooks/flutter_hooks.dart';

/// Debounced text of a [TextEditingController]. The field owns the keystrokes, so the screen
/// (and its long list) rebuilds only after the pause — not on every character.
String useDebouncedText(TextEditingController controller, [int ms = 300]) {
  final v = useState(controller.text);
  useEffect(() {
    Timer? t;
    void listen() {
      t?.cancel();
      t = Timer(Duration(milliseconds: ms), () => v.value = controller.text);
    }

    controller.addListener(listen);
    return () {
      t?.cancel();
      controller.removeListener(listen);
    };
  }, [controller, ms]);
  return v.value;
}
