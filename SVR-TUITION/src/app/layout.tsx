import { publicAppUrl } from '@/lib/app-url'
import { isStaging } from '@/lib/staging-guard'
import type { Metadata, Viewport } from "next";
import "./globals.css";
import { PwaInstallPrompt } from "@/components/ui/pwa-install-prompt";
import { ClientMetrics } from "@/components/ui/ClientMetrics";
import { VercelAnalytics } from "@/components/ui/VercelAnalytics";
import { StagingBanner } from "@/components/ui/StagingBanner";
import { Toaster } from "sonner";
import { MotionProvider } from "@/lib/motion";


import { ThemeProvider } from "@/components/theme-provider";
import { DownloadProvider } from "@/contexts/DownloadContext";

const supabaseOrigin = (() => {
  const supabaseUrl = process.env.NEXT_PUBLIC_SUPABASE_URL;
  if (!supabaseUrl) return null;

  try {
    return new URL(supabaseUrl).origin;
  } catch {
    return null;
  }
})();

const stagingEnv = isStaging()

export const metadata: Metadata = {
  title: {
    default: stagingEnv ? "[STAGING] SVR Tuition - Excellence in Education" : "SVR Tuition - Excellence in Education",
    template: stagingEnv ? "[STAGING] %s | SVR Tuition" : "%s | SVR Tuition",
  },
  description: "Premium tuition management platform for students, tutors, parents, and administrators. Track attendance, grades, payments, and more.",
  keywords: ["tuition", "education", "learning", "students", "tutors", "attendance", "grades", "online classes", "coaching"],
  authors: [{ name: "SVR Tuition" }],
  creator: "SVR Tuition",
  publisher: "SVR Tuition",
  formatDetection: {
    email: false,
    address: false,
    telephone: false,
  },
  metadataBase: new URL(publicAppUrl()),
  openGraph: {
    title: "SVR Tuition - Excellence in Education",
    description: "Premium tuition management platform for students, tutors, parents, and administrators.",
    type: "website",
    locale: "en_IN",
    siteName: "SVR Tuition",
  },
  twitter: {
    card: "summary_large_image",
    title: "SVR Tuition - Excellence in Education",
    description: "Premium tuition management platform for students, tutors, parents, and administrators.",
  },
  robots: stagingEnv
    ? {
        index: false,
        follow: false,
        googleBot: {
          index: false,
          follow: false,
        },
      }
    : {
        index: true,
        follow: true,
        googleBot: {
          index: true,
          follow: true,
          "max-video-preview": -1,
          "max-image-preview": "large",
          "max-snippet": -1,
        },
      },
  manifest: "/manifest.json",
  icons: {
    icon: [
      { url: "/favicon.ico", sizes: "any" },
      { url: "/icon-192.png", sizes: "192x192", type: "image/png" },
      { url: "/icon-512.png", sizes: "512x512", type: "image/png" },
    ],
    apple: [
      { url: "/apple-touch-icon.png", sizes: "180x180", type: "image/png" },
    ],
  },
  appleWebApp: {
    capable: true,
    statusBarStyle: "default",
    title: "SVR Tuition",
  },
};

export const viewport: Viewport = {
  width: "device-width",
  initialScale: 1,
  maximumScale: 5,
  userScalable: true,
  viewportFit: "cover",
  themeColor: [
    { media: "(prefers-color-scheme: light)", color: "#ffffff" },
    { media: "(prefers-color-scheme: dark)", color: "#0f172a" },
  ],
  colorScheme: "light dark",
};

export default function RootLayout({

  children,
}: Readonly<{
  children: React.ReactNode;
}>) {
  return (
    <html lang="en" suppressHydrationWarning className="scroll-smooth">
      <head>
        {/* PWA Meta Tags */}
        <meta name="application-name" content="SVR Tuition" />
        <meta name="apple-mobile-web-app-capable" content="yes" />
        <meta name="apple-mobile-web-app-status-bar-style" content="default" />
        <meta name="apple-mobile-web-app-title" content="SVR Tuition" />
        <meta name="mobile-web-app-capable" content="yes" />
        <meta name="msapplication-TileColor" content="#4f46e5" />

        {/* Connect to Supabase early */}
        {supabaseOrigin && <link rel="preconnect" href={supabaseOrigin} crossOrigin="anonymous" />}
        {supabaseOrigin && <link rel="dns-prefetch" href={supabaseOrigin} />}

        {/* Capture PWA install prompt early to avoid missing it during React hydration */}
        <script
          dangerouslySetInnerHTML={{
            __html: `
              window.deferredPWAInstallPrompt = null;
              window.addEventListener('beforeinstallprompt', function(e) {
                e.preventDefault();
                window.deferredPWAInstallPrompt = e;
              });
            `,
          }}
        />
      </head>
      <body
        suppressHydrationWarning
        className="font-sans antialiased min-h-screen bg-background text-foreground"
      >
        <ThemeProvider
          attribute="class"
          defaultTheme="system"
          enableSystem
          disableTransitionOnChange
        >
          <MotionProvider>
            <DownloadProvider>
              <StagingBanner />
              <ClientMetrics />
              {!stagingEnv && <VercelAnalytics />}
              {children}
              <Toaster position="top-center" richColors />
              <PwaInstallPrompt />
            </DownloadProvider>
          </MotionProvider>
        </ThemeProvider>
      </body>
    </html>
  );
}

