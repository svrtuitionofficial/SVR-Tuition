// Extends app.json. Android push (FCM) needs google-services.json at build time:
// EAS: upload it as a "file" environment variable named GOOGLE_SERVICES_JSON.
// Local: drop it at ./google-services.json. Without it push tokens cannot be issued on Android.
const fs = require('fs')

module.exports = ({ config }) => {
  const googleServicesFile = process.env.GOOGLE_SERVICES_JSON || (fs.existsSync('./google-services.json') ? './google-services.json' : undefined)
  if (googleServicesFile) config.android = { ...config.android, googleServicesFile }
  return config
}
