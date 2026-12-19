import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:svr_tuition/app.dart';
import 'package:svr_tuition/core/env.dart';
import 'package:svr_tuition/lib/push.dart';
import 'package:svr_tuition/lib/upi_payment.dart';
import 'package:svr_tuition/lib/whatsapp.dart';

void main() {
  group('Env staging isolation and fail-closed validation', () {
    test('returns no errors outside staging', () {
      expect(
        Env.validateConfig(
          appEnv: 'development',
          supabaseUrl: '',
          supabaseAnonKey: '',
          apiUrl: '',
        ),
        isEmpty,
      );
    });

    test('fails closed on unrecognized APP_ENV values', () {
      final errors = Env.validateConfig(
        appEnv: 'stagng',
        supabaseUrl: 'https://svr-staging-ref.supabase.co',
        supabaseAnonKey: 'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.staging-key',
        apiUrl: 'https://svr-tuition-staging.vercel.app',
      );
      expect(errors, hasLength(1));
      expect(errors.first, contains('Unrecognized APP_ENV'));
    });

    test('fails closed when required staging values are missing or placeholders', () {
      final errors = Env.validateConfig(
        appEnv: 'staging',
        supabaseUrl: 'https://YOUR-STAGING-PROJECT-REF.supabase.co',
        supabaseAnonKey: 'your_staging_anon_key_here',
        apiUrl: '',
      );
      expect(errors, hasLength(3));
      expect(errors.join(' '), contains('SUPABASE_URL'));
      expect(errors.join(' '), contains('SUPABASE_ANON_KEY'));
      expect(errors.join(' '), contains('API_URL'));
    });

    test('rejects production Supabase, production API URL, and production Drive folder in staging', () {
      final errors = Env.validateConfig(
        appEnv: 'staging',
        supabaseUrl: 'https://${Env.prodSupabaseRef}.supabase.co',
        supabaseAnonKey: 'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.staging-key',
        apiUrl: Env.prodApiUrl,
        doubtsFolderId: Env.prodDoubtsFolderId,
      );
      expect(errors, hasLength(3));
      expect(errors.any((e) => e.contains('production Supabase')), isTrue);
      expect(errors.any((e) => e.contains(Env.prodApiHost)), isTrue);
      expect(errors.any((e) => e.contains('GOOGLE_DRIVE_DOUBTS_FOLDER_ID')), isTrue);
    });

    test('allows loopback API URL in staging only when STAGING_ALLOW_LOCAL_ORIGIN is true', () {
      final blocked = Env.validateConfig(
        appEnv: 'staging',
        supabaseUrl: 'http://10.0.2.2:54321',
        supabaseAnonKey: 'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.staging-key',
        apiUrl: 'http://10.0.2.2:3000',
        allowLocalOrigin: false,
      );
      expect(blocked.any((e) => e.contains('STAGING_ALLOW_LOCAL_ORIGIN')), isTrue);

      final allowed = Env.validateConfig(
        appEnv: 'staging',
        supabaseUrl: 'http://10.0.2.2:54321',
        supabaseAnonKey: 'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.staging-key',
        apiUrl: 'http://10.0.2.2:3000',
        allowLocalOrigin: true,
      );
      expect(allowed, isEmpty);
    });

    test('accepts valid isolated hosted staging configuration', () {
      final errors = Env.validateConfig(
        appEnv: 'staging',
        supabaseUrl: 'https://svr-staging-ref.supabase.co',
        supabaseAnonKey: 'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.staging-key',
        apiUrl: 'https://svr-tuition-staging.vercel.app',
      );
      expect(errors, isEmpty);
    });

    test('placeholder and loopback detection helpers behave accurately', () {
      expect(Env.isPlaceholderValue(''), isTrue);
      expect(Env.isPlaceholderValue('your_anon_key_here'), isTrue);
      expect(Env.isPlaceholderValue('replace_with_token'), isTrue);
      expect(Env.isPlaceholderValue('eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.real'), isFalse);
      expect(Env.isLoopbackHost('10.0.2.2'), isTrue);
      expect(Env.isLoopbackHost('localhost'), isTrue);
      expect(Env.isLoopbackHost('svr-tuition-staging.vercel.app'), isFalse);
    });

    test('staging mode sandboxes WhatsApp, UPI, and Push when built with APP_ENV=staging', () async {
      if (!Env.isStaging) return;
      expect(Env.isWhatsAppSandboxed, isTrue);
      expect(Env.isUpiSandboxed, isTrue);
      expect(Env.isPushSandboxed, isTrue);
      expect(UpiConfig.merchantId, 'staging-test@upi');
      expect(await openWhatsApp('9876543210', 'Hi'), isFalse);
      expect(await openUpiLink('gpay://upi/pay?pa=test@upi'), isFalse);
      expect(await getPermissionStatus(), PushStatus.unsupported);
      expect(await subscribeToPush(), isNull);
    });
  });

  testWidgets('SvrApp fails closed when unconfigured and shows staging banner when configured for staging', (tester) async {
    await tester.pumpWidget(const ProviderScope(child: SvrApp()));
    await tester.pump();

    if (!Env.isSupabaseConfigured || !Env.isValidForEnvironment) {
      expect(find.text('Configuration Required'), findsOneWidget);
      expect(find.byType(Scaffold), findsOneWidget);
    } else if (Env.isStaging) {
      expect(find.text('STAGING · Synthetic data only · Outbound sandboxed'), findsOneWidget);
    }
    await tester.pump(const Duration(seconds: 3));
  });
}
