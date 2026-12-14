# SVR Tuition — Flutter

Native Flutter port of the React Native (Expo) app in `SVR/svr-tuition-mobile`. Same Supabase project, same
Next.js API routes, same screens, roles (student / tutor / parent / admin), notifications, offline queue,
UPI payments, biometric lock, quizzes, chat and deep links.

## Requirements

- Flutter 3.44+ (Dart 3.12+, built-in Kotlin), Android SDK 36, JDK 21; Xcode 16+ for iOS.
- `android/app/google-services.json` (already copied from the RN project) for FCM push.

## Configuration

Secrets are injected at build time via `--dart-define-from-file`:

```bash
cp env.example.json env.json   # then fill SUPABASE_ANON_KEY (and SENTRY_DSN if used)
```

`env.json` is git-ignored. Keys: `SUPABASE_URL`, `SUPABASE_ANON_KEY`, `API_URL`, `SENTRY_DSN`.

## Run

```bash
flutter pub get
flutter run --dart-define-from-file=env.json
```

## Build

For iPhone and Mac builds and the Safari install option, see the [Apple distribution guide](docs/APPLE_DISTRIBUTION.md).

```bash
flutter build apk --release --dart-define-from-file=env.json
flutter build appbundle --release --dart-define-from-file=env.json
```

Release signing: create `android/key.properties` (git-ignored) pointing at the existing upload keystore:

```
storeFile=../upload.keystore
storePassword=…
keyAlias=…
keyPassword=…
```

Release builds require the existing upload keystore and all four signing properties. Production builds require explicit API and Supabase URLs and the project’s legacy anon JWT. Debug builds remain available for staging.

## Tests

```bash
flutter analyze
flutter test
```

## Layout

```
lib/
  core/        env, storage (SharedPreferences), supabase client, api (Bearer → Next.js routes), retry
  auth/        auth_provider (Riverpod), roles/validation
  theme/       palette, light/dark ThemeColors, spacing/radius/typography tokens
  hooks/       useAsyncData (stale-while-revalidate + offline cache), useOnline, useLayout, useWindowed
  models/      one Dart class per Supabase table/view/RPC row
  lib/         business + platform modules (date utils, quiz parser, UPI, push, biometrics, uploads, offline queue…)
  ui/          design-system widgets (AppText, AppButton, AppCard, AppInput, sheets, toasts, skeletons, motion)
  shell/       AppHeader, MenuSheet, NotificationBell, OfflineBanner, PushPrompt, BiometricGate, RoleShell (tabs)
  components/  feature components (chat, payments, timings, calendar, students, auth, notifications, brand)
  navigation/  go_router: routes are the web paths (/student/homework/:id/view …) + role deep-link resolution
  screens/     auth, shared, student, tutor, parent, admin
```

## Deep links

- `svrtuition://auth/callback?code=…` and `https://svr-tuition.vercel.app/auth/callback?code=…` — OAuth / password recovery (PKCE).
- `svrtuition://student/...`, `https://svr-tuition.vercel.app/<role>/...` and push payload `url` — routed after sign-in, restricted to the signed-in role (parents get the `/parent` twin of `/student` links).

## Push

The backend sends through the Expo Push API. The app obtains an FCM token, exchanges it for an
`ExponentPushToken` via `exp.host/--/api/v2/push/getExpoPushToken`, and registers it with
`/api/push/subscribe` exactly as the RN app did — no backend change required.

## Not carried over

- iOS push needs `ios/Runner/GoogleService-Info.plist` (not in the RN repo); until added, push reports `unsupported` on iOS.

- Expo OTA updates (`expo-updates`) — Flutter ships full binaries; use Play/App Store releases.
