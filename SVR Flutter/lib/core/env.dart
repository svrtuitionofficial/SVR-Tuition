/// Build-time configuration. Supplied with `--dart-define-from-file=env.json`
/// (or `--dart-define-from-file=env.staging.json` for staging). Never hardcode secrets here.
class Env {
  Env._();

  static const prodSupabaseRef = 'vgdlqzytxbgphqfkqfyl';
  static const prodApiUrl = 'https://svr-tuition.vercel.app';
  static const prodApiHost = 'svr-tuition.vercel.app';
  static const prodDoubtsFolderId = '1kfOgEapbsY_c3jg8tViyGOrnkUL0rKgO';
  static const prodAndroidPackage = 'com.svrtuition.app';
  static const prodEasProjectId = 'cea35bea-f41e-488f-8bb4-07434bb6c21f';

  static const _appEnvRaw = String.fromEnvironment('APP_ENV', defaultValue: '');
  static const supabaseUrl = String.fromEnvironment('SUPABASE_URL', defaultValue: '');
  static const supabaseAnonKey = String.fromEnvironment('SUPABASE_ANON_KEY', defaultValue: '');
  static const _apiUrlRaw = String.fromEnvironment('API_URL', defaultValue: '');
  static const sentryDsn = String.fromEnvironment('SENTRY_DSN', defaultValue: '');
  static const _deepLinkSchemeRaw = String.fromEnvironment('DEEP_LINK_SCHEME', defaultValue: '');
  static const _androidAppIdRaw = String.fromEnvironment('ANDROID_APPLICATION_ID', defaultValue: '');
  static const _easProjectIdRaw = String.fromEnvironment('EAS_PROJECT_ID', defaultValue: '');
  static const _doubtsFolderIdRaw = String.fromEnvironment('GOOGLE_DRIVE_DOUBTS_FOLDER_ID', defaultValue: '');

  static const allowLocalOrigin = bool.fromEnvironment('STAGING_ALLOW_LOCAL_ORIGIN', defaultValue: false);
  static const allowRealWhatsApp = bool.fromEnvironment('STAGING_ALLOW_REAL_WHATSAPP', defaultValue: false);
  static const allowRealUpi = bool.fromEnvironment('STAGING_ALLOW_REAL_UPI', defaultValue: false);
  static const allowRealPush = bool.fromEnvironment('STAGING_ALLOW_REAL_PUSH', defaultValue: false);

  static String get appEnv => normalizeAppEnv(_appEnvRaw);
  static bool get isStaging => appEnv == 'staging';
  static bool get isProduction => appEnv == 'production';
  static String get appLabel => isStaging ? 'SVR Tuition (Staging)' : 'SVR Tuition';

  /// Deployed Next.js backend (API routes are reused, not duplicated). No trailing slash.
  /// In staging, never falls back to the production URL.
  static String get apiUrl {
    final trimmed = _apiUrlRaw.trim();
    if (trimmed.isEmpty) {
      return isStaging ? '' : prodApiUrl;
    }
    return trimmed.endsWith('/') ? trimmed.substring(0, trimmed.length - 1) : trimmed;
  }

  static String get deepLinkScheme {
    final trimmed = _deepLinkSchemeRaw.trim();
    if (trimmed.isNotEmpty) return trimmed;
    return isStaging ? 'svrtuition-staging' : 'svrtuition';
  }

  static String get androidPackageName {
    final trimmed = _androidAppIdRaw.trim();
    if (trimmed.isNotEmpty) return trimmed;
    return isStaging ? '$prodAndroidPackage.staging' : prodAndroidPackage;
  }

  static String get easProjectId {
    final trimmed = _easProjectIdRaw.trim();
    if (trimmed.isNotEmpty) return trimmed;
    return isStaging ? '' : prodEasProjectId;
  }

  /// Google Drive Doubts folder ID. Never falls back to production in staging.
  static String get doubtsFolderId {
    final trimmed = _doubtsFolderIdRaw.trim();
    if (trimmed.isNotEmpty) return trimmed;
    return isStaging ? '' : prodDoubtsFolderId;
  }

  static bool get isWhatsAppSandboxed => isStaging && !allowRealWhatsApp;
  static bool get isUpiSandboxed => isStaging && !allowRealUpi;
  static bool get isPushSandboxed => isStaging && !allowRealPush;

  static bool get isSupabaseConfigured =>
      supabaseUrl.startsWith('http') &&
      supabaseAnonKey.length > 20 &&
      !isPlaceholderValue(supabaseAnonKey) &&
      !isPlaceholderValue(supabaseUrl);

  static List<String> get validationErrors => validateConfig(
        appEnv: appEnv,
        supabaseUrl: supabaseUrl,
        supabaseAnonKey: supabaseAnonKey,
        apiUrl: apiUrl,
        doubtsFolderId: _doubtsFolderIdRaw,
        allowLocalOrigin: allowLocalOrigin,
      );

  static bool get isValidForEnvironment => validationErrors.isEmpty;

  static String get configurationError {
    final errs = validationErrors;
    if (errs.isNotEmpty) {
      return 'Configuration error (fail-closed): ${errs.join('; ')}';
    }
    return 'Supabase project credentials are not configured. Please supply SUPABASE_URL and SUPABASE_ANON_KEY via --dart-define-from-file=${isStaging ? 'env.staging.json' : 'env.json'}.';
  }

  static String normalizeAppEnv(String raw) {
    final v = raw.trim().toLowerCase();
    if (v.isEmpty) return 'development';
    if (v == 'staging' || v == 'stage' || v == 'preview') return 'staging';
    if (v == 'production' || v == 'prod') return 'production';
    if (v == 'development' || v == 'dev') return 'development';
    return 'invalid';
  }

  static bool isPlaceholderValue(String raw) {
    final v = raw.trim().toLowerCase();
    if (v.isEmpty) return true;
    return v == 'placeholder' ||
        v.startsWith('your_') ||
        v.startsWith('replace_with_') ||
        v.contains('your-staging-project-ref') ||
        (v.startsWith('<') && v.endsWith('>'));
  }

  static bool isLoopbackHost(String host) {
    final h = host.trim().toLowerCase();
    return h == 'localhost' || h == '127.0.0.1' || h == '0.0.0.0' || h == '10.0.2.2' || h == '::1' || h == '[::1]';
  }

  static List<String> validateConfig({
    required String appEnv,
    required String supabaseUrl,
    required String supabaseAnonKey,
    required String apiUrl,
    String doubtsFolderId = '',
    bool allowLocalOrigin = false,
  }) {
    final normalized = normalizeAppEnv(appEnv);
    if (normalized == 'invalid') {
      return ['Unrecognized APP_ENV "$appEnv" (expected development, staging, or production)'];
    }
    if (normalized != 'staging') return const [];
    final errors = <String>[];

    final sbUri = Uri.tryParse(supabaseUrl.trim());
    if (sbUri == null || !sbUri.hasScheme || (sbUri.scheme != 'https' && sbUri.scheme != 'http') || isPlaceholderValue(supabaseUrl)) {
      errors.add('SUPABASE_URL must be a valid staging URL');
    } else {
      if (sbUri.host.toLowerCase().contains(prodSupabaseRef)) {
        errors.add('SUPABASE_URL must not point to the production Supabase project');
      }
      if (sbUri.scheme != 'https' && !isLoopbackHost(sbUri.host)) {
        errors.add('SUPABASE_URL must use https:// (http:// is allowed only for loopback)');
      }
    }

    if (isPlaceholderValue(supabaseAnonKey) || supabaseAnonKey.trim().length <= 20) {
      errors.add('SUPABASE_ANON_KEY must be set to a valid staging anon key');
    }

    final apiUri = Uri.tryParse(apiUrl.trim());
    if (apiUri == null || !apiUri.hasScheme || (apiUri.scheme != 'https' && apiUri.scheme != 'http') || isPlaceholderValue(apiUrl)) {
      errors.add('API_URL must be set to a valid staging backend URL');
    } else {
      if (apiUri.host.toLowerCase() == prodApiHost || apiUri.host.toLowerCase() == 'www.$prodApiHost') {
        errors.add('API_URL must not point to production ($prodApiHost)');
      }
      if (isLoopbackHost(apiUri.host) && !allowLocalOrigin) {
        errors.add('API_URL cannot be localhost/loopback in staging unless STAGING_ALLOW_LOCAL_ORIGIN=true');
      }
    }

    if (doubtsFolderId.trim() == prodDoubtsFolderId) {
      errors.add('GOOGLE_DRIVE_DOUBTS_FOLDER_ID must not reference production Drive folder');
    }

    return errors;
  }
}
