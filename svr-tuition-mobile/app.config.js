// Extends app.json. Android push (FCM) needs google-services.json at build time:
// EAS: upload it as a "file" environment variable named GOOGLE_SERVICES_JSON.
// Local: drop it at ./google-services.json. Without it push tokens cannot be issued on Android.
const fs = require('fs')

module.exports = ({ config }) => {
  const googleServicesFile = process.env.GOOGLE_SERVICES_JSON || (fs.existsSync('./google-services.json') ? './google-services.json' : undefined)
  if (googleServicesFile) config.android = { ...config.android, googleServicesFile }

  // Sentry build plugin (release source-map / dSYM upload) only when the build has credentials.
  // Without SENTRY_AUTH_TOKEN the native upload step would fail the build; the JS SDK still reports
  // crashes at runtime via EXPO_PUBLIC_SENTRY_DSN, just without symbolicated stack traces.
  if (process.env.SENTRY_AUTH_TOKEN && process.env.SENTRY_ORG && process.env.SENTRY_PROJECT) {
    config.plugins = [
      ...(config.plugins ?? []),
      ['@sentry/react-native/expo', { url: 'https://sentry.io/', organization: process.env.SENTRY_ORG, project: process.env.SENTRY_PROJECT }],
    ]
  }
  return config
}
