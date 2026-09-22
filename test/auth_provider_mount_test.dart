// Regression: AuthNotifier.build() called _init(), whose body touched `state` before its first await.
// Riverpod rejects that while build() is still on the stack:
//   Bad state: Tried to read the state of an uninitialized provider.
// _init() then died, so the session was never read, `initializing` never cleared and the app sat on the
// splash spinner until the 2 s failsafe timer, then landed with no auth wiring at all.
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:svr_tuition/auth/auth_provider.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    // Real client, unreachable host: no stored session means initialize() never touches the network.
    await Supabase.initialize(url: 'http://127.0.0.1:1', anonKey: 'test-anon-key'); // ignore: deprecated_member_use
  });

  test('authProvider initialises without reading state during build', () async {
    final errors = <Object>[];
    late ProviderContainer container;
    await runZonedGuarded(() async {
      container = ProviderContainer();
      addTearDown(container.dispose);
      final first = container.read(authProvider);
      expect(first.initializing, isTrue);
      // _init() must finish on its own (no session → initializing cleared), well inside the 2 s failsafe.
      for (var i = 0; i < 20 && container.read(authProvider).initializing; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 25));
      }
    }, (e, _) => errors.add(e));

    expect(errors.whereType<StateError>().map((e) => e.message), isEmpty, reason: 'build() must not read state on the same stack');
    expect(container.read(authProvider).initializing, isFalse, reason: '_init() must clear initializing itself, not the failsafe timer');
  });
}
