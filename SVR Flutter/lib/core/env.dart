/// Build-time configuration. Supplied with `--dart-define-from-file=env.json`
/// (see env.example.json). Never hardcode secrets here.
class Env {
  Env._();

  static const supabaseUrl = String.fromEnvironment('SUPABASE_URL', defaultValue: '');
  static const supabaseAnonKey = String.fromEnvironment('SUPABASE_ANON_KEY', defaultValue: '');
  static const _apiUrlRaw = String.fromEnvironment('API_URL', defaultValue: 'https://svr-tuition.vercel.app');
  static const sentryDsn = String.fromEnvironment('SENTRY_DSN', defaultValue: '');

  /// Deployed Next.js backend (API routes are reused, not duplicated). No trailing slash.
  static String get apiUrl => _apiUrlRaw.endsWith('/') ? _apiUrlRaw.substring(0, _apiUrlRaw.length - 1) : _apiUrlRaw;

  /// Google Drive Doubts folder ID
  static const doubtsFolderId = String.fromEnvironment('GOOGLE_DRIVE_DOUBTS_FOLDER_ID', defaultValue: '1kfOgEapbsY_c3jg8tViyGOrnkUL0rKgO');

  static bool get isSupabaseConfigured =>
      supabaseUrl.startsWith('http') && supabaseAnonKey.length > 20 && supabaseAnonKey != 'your_anon_key_here';
}
