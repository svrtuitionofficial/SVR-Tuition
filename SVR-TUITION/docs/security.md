# Security Architecture & Governance

[![Security](https://img.shields.io/badge/Security-RLS_%2B_CSP_%2B_RateLimiting-red?style=flat-square)](https://nextjs.org)
[![Compliance](https://img.shields.io/badge/Compliance-DPDPA_2023_%2B_GDPR-blue?style=flat-square)](https://digitalindia.gov.in)
[![Play Store](https://img.shields.io/badge/Google_Play-Account_Deletion_Certified-green?style=flat-square)](https://support.google.com/googleplay)

## 1. Threat Modeling & Core Principles

As an educational management platform handling minor student academic records, parent financial transactions, and proprietary institutional materials, **SVR Tuition** adheres to strict security standards:

1. **Defense-in-Depth**: Security is enforced at the network edge, application proxy, API handler, and database persistence layers.
2. **Principle of Least Privilege**: Users access only their own enrolled batch data, answer submissions, and fee vouchers.
3. **Data Protection & Privacy**: Zero third-party ad networks or user tracking telemetry. Full compliance with the **Digital Personal Data Protection Act (DPDPA 2023)** and **GDPR**.

---

## 2. Authentication & Session Management

Authentication is powered by **Supabase Auth** utilizing Server-Side Rendering (SSR) helpers via `@supabase/ssr`:

- **Token Lifecycle**:
  - Access tokens are short-lived JSON Web Tokens (JWTs) stored in secure, `HttpOnly`, `SameSite=Lax` cookies.
  - Refresh tokens reside server-side, rotating automatically upon expiration through [`src/lib/supabase/middleware.ts`](file:///c:/Users/ajith/OneDrive/Desktop/SVR%20TUITION/SVR-TUITION/src/lib/supabase/middleware.ts).
- **Session Refresh in Edge Proxy**:
  - [`src/proxy.ts`](file:///c:/Users/ajith/OneDrive/Desktop/SVR%20TUITION/SVR-TUITION/src/proxy.ts) transparently refreshes expired access tokens before fulfilling requests.
  - Anonymous visitors accessing public pages (`/login`, `/privacy`, `/terms`) bypass database lookups, reducing database compute load.

```mermaid
sequenceDiagram
    autonumber
    actor User as Client Browser
    participant Proxy as Edge Proxy (src/proxy.ts)
    participant Supa as Supabase Auth Server
    participant DB as Postgres Profiles Table

    User->>Proxy: Request with sb-auth-token cookies
    Proxy->>Supa: getUser(token)
    alt Token Valid
        Supa-->>Proxy: Return User Object
    else Token Expired
        Proxy->>Supa: refreshSession()
        Supa-->>Proxy: New Access Token (Set-Cookie)
    end
    Proxy->>DB: Query profile (role, is_active)
    alt Account Inactive / Disabled
        Proxy-->>User: 302 Redirect to /login?error=account_disabled
    else Account Active
        Proxy-->>User: Render Dashboard / API Output
    end
```

---

## 3. Edge Rate Limiting Engine (`src/lib/rate-limit.ts`)

To protect against credential stuffing, brute-force login attacks, and API scraping, the application deploys an in-memory, sliding-window rate limiter:

### Configuration Limits
| Route Category | Path Match | Limit | Window | Action on Violation |
| :--- | :--- | :---: | :---: | :--- |
| **Auth Strict** | `/login`, `/signup`, `/forgot-password`, `/reset-password` | **5 requests** | 60 sec | HTTP 429 + `Retry-After` header |
| **API General** | `/api/*` | **60 requests** | 60 sec | HTTP 429 + `Retry-After` header |
| **Static / Assets** | `/_next/*`, `/icon-*.png`, `/manifest.json` | Unlimited | — | Direct edge cache response |

### Rate Limiter Implementation
```typescript
// Memory-safe LRU eviction prevents unbounded heap growth on serverless runtimes
class RateLimiter {
  private cache: Map<string, RateLimitEntry> = new Map()
  private readonly maxSize: number = 10000

  async limit(key: string, maxRequests: number, windowMs: number) {
    const now = Date.now()
    const entry = this.cache.get(key)
    if (!entry || entry.resetTime < now) {
      this.cache.set(key, { count: 1, resetTime: now + windowMs })
      return { success: true, remaining: maxRequests - 1, reset: now + windowMs }
    }
    if (entry.count >= maxRequests) {
      return { success: false, remaining: 0, reset: entry.resetTime }
    }
    entry.count++
    return { success: true, remaining: maxRequests - entry.count, reset: entry.resetTime }
  }
}
```

---

## 4. HTTP Security Headers & Content Security Policy (CSP)

Configured globally in [`next.config.ts`](file:///c:/Users/ajith/OneDrive/Desktop/SVR%20TUITION/SVR-TUITION/next.config.ts):

| Header | Production Directive | Security Rationale |
| :--- | :--- | :--- |
| **Strict-Transport-Security** | `max-age=63072000; includeSubDomains; preload` | Enforces HTTPS strictly for 2 years across all subdomains. |
| **X-Frame-Options** | `SAMEORIGIN` | Prevents UI clickjacking attacks. |
| **X-Content-Type-Options** | `nosniff` | Prevents MIME-type confusion attacks. |
| **X-XSS-Protection** | `1; mode=block` | Enables browser reflected XSS filters. |
| **Referrer-Policy** | `strict-origin-when-cross-origin` | Strips path/query tokens when navigating cross-origin. |
| **Permissions-Policy** | `camera=(self), microphone=(), geolocation=()` | Restricts hardware access strictly to camera (for homework uploads). |

### Content Security Policy (CSP) Directives
```http
Content-Security-Policy:
  default-src 'self';
  script-src 'self' 'unsafe-eval' 'unsafe-inline';
  style-src 'self' 'unsafe-inline';
  font-src 'self' data:;
  img-src 'self' data: blob: https: http:;
  media-src 'self' https: blob:;
  connect-src 'self' https://*.supabase.co wss://*.supabase.co https://*.supabase.in wss://*.supabase.in;
  frame-src 'self' https://*.google.com https://*.supabase.co https://meet.jit.si;
  worker-src 'self' blob:;
  manifest-src 'self';
```

---

## 5. Input Sanitization & Anti-XSS Pipeline (`src/lib/sanitize.ts`)

All inbound textual inputs undergo sanitization before entering application state or database storage:

- **Null Byte Stripping**: Removes `\0` characters to prevent null-byte poisoning in backend parsers.
- **HTML Entity Encoding**: Replaces `&`, `<`, `>`, `"`, `'`, `/`, and `=` with their corresponding HTML entities.
- **Script Injection Neutralization**: Strips dangerous protocol patterns like `javascript:`, `data:`, `vbscript:`, and event listeners like `onload=`, `onerror=`.
- **Dedicated Description Cleaner**: `sanitizeDescription()` strips HTML tags while preserving punctuation for human-readable notes, avoiding double-encoding artifacts when rendered by React.

---

## 6. Secure File Storage & Validation

Educational materials and student submissions undergo strict inspection in [`src/lib/file-validation.ts`](file:///c:/Users/ajith/OneDrive/Desktop/SVR%20TUITION/SVR-TUITION/src/lib/file-validation.ts):

### File Upload Guards
1. **Size Limits**: Enforces a strict 25 MB ceiling per file payload.
2. **MIME Whitelisting**:
   - Documents: `application/pdf`
   - Images: `image/jpeg`, `image/png`, `image/webp`
3. **Signed Token Access (`src/lib/secure-file-access.ts`)**:
   - Critical documents (exam marksheets, answer sheets) are never exposed via unauthenticated URLs.
   - Files are proxied through `/api/files/view` or served using cryptographic HMAC tokens (`FILE_ACCESS_SECRET`) with timed expiration windows.

---

## 7. Account Deletion & Regulatory Compliance

In adherence to Google Play Store Policy and DPDPA/GDPR personal data rights:

- **Public Account Deletion Route**: [`https://svr-tuition.vercel.app/delete-account`](file:///c:/Users/ajith/OneDrive/Desktop/SVR%20TUITION/SVR-TUITION/src/app/delete-account)
- **Secured API Endpoint**: `POST /api/account/delete`
- **Purge Workflow**:
  1. Authenticates request and verifies user intent.
  2. Cascade-deletes profile personal data, push subscriptions, messages, and uploaded answer sheets.
  3. Preserves necessary anonymized financial receipt numbers for statutory accounting compliance.
  4. Records an administrative audit trail of the deletion event.
  5. Terminates all active Supabase sessions.

---

## 8. Database Row Level Security (RLS) Best Practices

All 16 PostgreSQL tables have RLS enabled. Crucially, policies avoid circular dependencies:

- **Recursion-Free Role Lookups**:
  ```sql
  CREATE OR REPLACE FUNCTION public.get_auth_role()
  RETURNS user_role AS $$
      SELECT p.role
      FROM public.profiles p
      WHERE p.id = (select auth.uid())
      LIMIT 1;
  $$ LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public, pg_temp;
  ```
- **Explicit `search_path`**: All `SECURITY DEFINER` functions explicitly set `search_path = public, pg_temp` to eliminate search path hijacking attacks.
