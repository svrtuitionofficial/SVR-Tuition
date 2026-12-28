import type { NextConfig } from "next";

const resolvedAppEnv = (() => {
  const raw = (process.env.APP_ENV || process.env.NEXT_PUBLIC_APP_ENV || '').trim().toLowerCase()
  if (raw) return raw
  if (process.env.VERCEL_ENV?.trim().toLowerCase() === 'preview') return 'staging'
  return ''
})()
const isStagingBuild = resolvedAppEnv === 'staging' || resolvedAppEnv === 'stage' || resolvedAppEnv === 'preview'

const supabaseUrl = process.env.NEXT_PUBLIC_SUPABASE_URL
const supabaseConnectSources = (() => {
  if (!supabaseUrl) return ''
  try {
    const url = new URL(supabaseUrl)
    const loopback = ['localhost', '127.0.0.1', '[::1]'].includes(url.hostname)
    if (url.protocol !== 'https:' && !(url.protocol === 'http:' && loopback)) return ''
    return ` ${url.origin} ${url.protocol === 'https:' ? 'wss:' : 'ws:'}//${url.host}`
  } catch {
    return ''
  }
})()
const supabaseHost = (() => {
  if (!supabaseUrl) return null
  try {
    return new URL(supabaseUrl).hostname
  } catch {
    return null
  }
})()

type RemotePattern = NonNullable<NonNullable<NextConfig['images']>['remotePatterns']>[number]

const supabaseBuckets = [
  'test-papers',
  'test-submissions',
  'homework',
  'chat-attachments',
  'avatars',
]

const supabaseRemotePatterns: RemotePattern[] = supabaseHost
  ? supabaseBuckets.flatMap((bucket) => [
    {
      protocol: 'https',
      hostname: supabaseHost,
      pathname: `/storage/v1/object/public/${bucket}/**`,
    },
    {
      protocol: 'https',
      hostname: supabaseHost,
      pathname: `/storage/v1/object/sign/${bucket}/**`,
    },
  ])
  : []

const isProduction = process.env.NODE_ENV === 'production'
const cspScriptSrc = isProduction
  ? "script-src 'self' 'unsafe-inline'"
  : "script-src 'self' 'unsafe-eval' 'unsafe-inline'"

const nextConfig: NextConfig = {
  ...(isStagingBuild ? { env: { NEXT_PUBLIC_APP_ENV: 'staging' } } : {}),

  turbopack: {
    root: process.cwd(),
  },

  // Enable React strict mode for better development
  reactStrictMode: true,

  // Avoid exposing framework signature and keep static response handling lean.
  poweredByHeader: false,

  // Image optimization
  images: {
    remotePatterns: [
      ...supabaseRemotePatterns,
      {
        protocol: 'https',
        hostname: 'drive.google.com',
      },
      {
        protocol: 'https',
        hostname: 'lh3.googleusercontent.com', // Google user avatars
      },
    ],
    formats: ['image/avif', 'image/webp'],
  },

  // Redirect legacy /parent/* routes to the unified /student/* portal.
  async redirects() {
    return [
      {
        source: '/parent',
        destination: '/student',
        permanent: false,
      },
      {
        source: '/parent/:path*',
        destination: '/student/:path*',
        permanent: false,
      },
    ]
  },

  // Security Headers
  async headers() {
    return [
      {
        source: '/.well-known/assetlinks.json',
        headers: [
          {
            key: 'Content-Type',
            value: 'application/json',
          },
          {
            key: 'Cache-Control',
            value: 'public, max-age=3600',
          },
        ],
      },
      {
        // Apply headers to all routes
        source: '/:path*',
        headers: [
          {
            key: 'X-DNS-Prefetch-Control',
            value: 'on',
          },
          {
            key: 'Strict-Transport-Security',
            value: 'max-age=63072000; includeSubDomains; preload',
          },
          {
            key: 'X-Frame-Options',
            value: 'SAMEORIGIN',
          },
          {
            key: 'X-Content-Type-Options',
            value: 'nosniff',
          },
          {
            key: 'X-XSS-Protection',
            value: '1; mode=block',
          },
          {
            key: 'Referrer-Policy',
            value: 'strict-origin-when-cross-origin',
          },
          {
            key: 'Permissions-Policy',
            value: 'camera=(self), microphone=(self), geolocation=(), interest-cohort=()',
          },
          ...(isStagingBuild
            ? [{ key: 'X-Robots-Tag', value: 'noindex, nofollow, noarchive' }]
            : []),
          {
            // Content Security Policy (drop 'unsafe-eval' in production builds)
            key: 'Content-Security-Policy',
            value: [
              "default-src 'self'",
              cspScriptSrc,
              "style-src 'self' 'unsafe-inline'",
              "font-src 'self' data:",
              "img-src 'self' data: blob: https: http:",
              "media-src 'self' https: blob:",
              `connect-src 'self' https://*.supabase.co wss://*.supabase.co https://*.supabase.in wss://*.supabase.in${supabaseConnectSources}`,
              "frame-src 'self' https://*.google.com https://*.supabase.co https://*.supabase.in",
              "worker-src 'self' blob:",
              "manifest-src 'self'",
            ].join('; '),
          },
        ],
      },
      {
        source: '/auth/:path*',
        headers: [
          {
            key: 'Cache-Control',
            value: 'no-store, max-age=0',
          },
        ],
      },
      {
        source: '/api/auth/:path*',
        headers: [
          {
            key: 'Cache-Control',
            value: 'no-store, max-age=0',
          },
        ],
      },
    ]
  },

  // Experimental features for critical-path CSS handling and optimized barrel imports.
  // Keep inlineCss disabled so the CSS bundle is cached once instead of duplicated across HTML & RSC payloads.
  experimental: {
    optimizeCss: true,
    optimizePackageImports: ['lucide-react', 'date-fns', 'framer-motion', 'recharts'],
  },

  // Ensure bundled report-card Noto fonts are traced into serverless functions that build PDFs.
  outputFileTracingIncludes: {
    '/api/report-cards/**': ['./src/lib/report-card/fonts/**/*'],
    '/api/cron/weekly-report': ['./src/lib/report-card/fonts/**/*'],
  },

  // Increase body size limit for Google Drive file uploads (25MB)
  serverExternalPackages: ['fontkit'],
};

export default nextConfig;
