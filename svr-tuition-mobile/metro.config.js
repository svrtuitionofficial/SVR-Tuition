// Sentry's Metro wrapper adds debug-id annotations so release source maps symbolicate; otherwise identical to Expo defaults.
const path = require('path')
const { getSentryExpoConfig } = require('@sentry/react-native/metro')

const config = getSentryExpoConfig(__dirname)

// `lucide-react-native` is an 1800-icon barrel that Metro cannot tree-shake: every icon module would be evaluated
// at boot. Redirect the bare specifier to the generated per-icon shim (scripts/gen-lucide-shim.mjs).
const lucideShim = path.resolve(__dirname, 'src/lib/lucide-icons.ts')
const upstreamResolve = config.resolver.resolveRequest
config.resolver.resolveRequest = (context, moduleName, platform) => {
  if (moduleName === 'lucide-react-native' && context.originModulePath !== lucideShim) {
    return { type: 'sourceFile', filePath: lucideShim }
  }
  return (upstreamResolve ?? context.resolveRequest)(context, moduleName, platform)
}

module.exports = config
