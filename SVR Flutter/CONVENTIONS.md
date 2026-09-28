# SVR Tuition — Flutter port conventions

Port of the React Native app in `../src` (Expo 57). Feature-for-feature, screen-for-screen. Read the RN
source file you are porting **in full** before writing Dart. Preserve every Supabase query, API call,
validation rule, copy string, colour, and layout decision. Do not invent features; do not drop any.

Source tree mapping (RN → Flutter):

| RN (`../src`)              | Flutter (`lib/`)                      |
|----------------------------|---------------------------------------|
| `lib/env.ts`               | `core/env.dart` (`Env.apiUrl`, ...)   |
| `lib/supabase.ts`          | `core/supabase.dart` (`supabase` getter, `getAccessToken()`, `rejoinRealtime()`) |
| `lib/api.ts`, `retry.ts`   | `core/api.dart` (`api<T>(path, body:, method:, formData:)`, `resolveFileUrl`, `absoluteApiUrl`, `isApiOrigin`, `ApiError`, `isNetworkError`, `isTransientError`, `withRetry`, `errorMessage(e)`) |
| `lib/storage.ts`           | `core/storage.dart` (`Storage.getJSON/setJSON/remove/removeByPrefix/pruneCache`, `StorageKeys.*`) |
| `theme/*`                  | `theme/theme.dart` (`Palette.blue[600]`, `Spacing.md`, `Radii.xl`, `FontSizes.lg`, `Shadows.card`, `kTouchTarget`, `themeProvider`, `colorsProvider`, `isDarkProvider`, `ThemeColors`) |
| `auth/AuthProvider.tsx`    | `auth/auth_provider.dart` (`authProvider`, `AuthState`, `AuthNotifier.login/signup/signInWithGoogle/completeProfile/forgotPassword/updatePassword/signOut/refreshProfile/deleteAccount`, `sessionProvider`, `profileProvider`, `roleProvider`, `userIdProvider`) |
| `auth/roles.ts`            | `auth/roles.dart` (`isProfileComplete`, `chatRestriction`, `validateStudentDetails`, `StudentDetails`, `phoneRe`, `dateRe`) |
| `hooks/useAsyncData.ts`    | `hooks/use_async_data.dart` (`useAsyncData<T>(fetcher, cacheKey:, keys:, enabled:, decode:, encode:)` → `AsyncData<T>{data, loading, refreshing, error, fromCache, refetch(), refresh(), setData(fn)}`; `clearMemoryCache()`, `useOnAppResume(cb)`, `useRouteRefocus(cb)`, `routeObserver`) |
| (new, no RN twin)          | `hooks/use_paged_query.dart` (`usePagedQuery<T>(fetchPage, cacheKey:, keys:, enabled:, pageSize:, idOf:, decodeItem:, encodeItem:)` → `PagedData<T>{items, loading, refreshing, loadingMore, hasMore, error, moreError, fromCache, loadMore(), refresh(), refetch(), update(edit)}`; `PageRequest{from, size, to, after, isFirst}`; pair with `PagedFooter(data:, auto:)` from `ui/paged_footer.dart`) |
| `hooks/useOnline.ts`       | `hooks/use_online.dart` (`useOnline()`, `onlineProvider`, `isOnlineNow()`) |
| `hooks/useLayout.ts`       | `hooks/use_layout.dart` (`useLayout()` → `LayoutInfo`) |
| `hooks/useWindowed.ts`     | `hooks/use_windowed.dart` (`useWindowed(items)`) |
| `lib/device-tier.ts`       | `lib/device_tier.dart` |
| `lib/monitoring.ts`        | `lib/monitoring.dart` (`captureException`, `setMonitoringUser`) |
| `types/database.ts`        | `models/*.dart` (one file per table, `fromJson`/`toJson`, snake_case JSON keys) |
| `navigation/roleNav.ts`    | `navigation/role_nav.dart` (`roleNav`, `roleTabs`, `roleTheme`, `roleRoot`, `roleTarget`, `screenForWebPath`) |
| `components/ui/*`          | `ui/*.dart` |
| `components/shell/*`       | `shell/*.dart` |
| `components/<x>/*`         | `components/<x>/*.dart` |
| `screens/<role>/X.tsx`     | `screens/<role>/x_screen.dart` |

## Stack

- Flutter 3.44 / Dart 3.12, `hooks_riverpod` + `flutter_hooks`. Screens are `HookConsumerWidget`.
  React `useState/useEffect/useMemo/useCallback/useRef` → `useState/useEffect/useMemoized/useCallback/useRef`.
  React context (`useAuth()`, `useTheme()`, `useToast()`) → `ref.watch(authProvider)`, `ref.watch(colorsProvider)`, `ref.read(toastProvider)`.
- Navigation: `go_router`. **Routes are the web paths** (`/student/homework/:id/view`, `/tutor/chat/:studentId`, …).
  Navigate with `context.push(path)` (stack push) or `context.go(path)` (tab switch / replace). Pass optional
  args as query params (`/student/payments?pay=<id>`) or `extra:` for rich objects (tutorName etc.).
  Screen constructors take route params as named constructor args.
- Supabase: `supabase.from('table').select(...)` returns `List<Map<String, dynamic>>`; wrap in models with `X.fromJson`.
  Realtime: `supabase.channel(name).onPostgresChanges(...).subscribe()`; unsubscribe in `useEffect` cleanup.
- Icons: `lucide_icons_flutter` → `Icon(LucideIcons.bookOpen, size: 18, color: c.mutedForeground)`.
  lucide-react-native names map to lowerCamel: `BarChart3`→`chartColumn`, `AlertCircle`→`circleAlert`,
  `CheckCircle2`→`circleCheck`, `CheckCircle`→`circleCheckBig`, `HelpCircle`→`circleQuestionMark`,
  `Edit`→`squarePen`, `Edit2`→`pen`, `Edit3`→`penLine`, `Filter`→`funnel`, `Home`→`house`, `ImageIcon`→`image`,
  `History`→`rotateCcwClock`, `Fingerprint`→`fingerprintPattern`, `AlertTriangle`→`triangleAlert`,
  `MessageCircleQuestionMark`→`messageCircleQuestionMark`, `XCircle`→`circleX`, `Loader2`→`loaderCircle`,
  `MoreVertical`→`ellipsisVertical`, `MoreHorizontal`→`ellipsis`, `PlusCircle`→`circlePlus`, `Trash`→`trash`, `Trash2`→`trash2`.
  If a name does not exist, pick the closest Lucide glyph.
- Images: `Image.asset('assets/…')`, `CachedNetworkImage` for remote. Assets: `assets/avatars/{boy,girl}.profile.jpeg`,
  `assets/logos/{gpay,paytm,phonepe,upi,whatsapp}.png`, `assets/svr-logo.jpeg`, `assets/icon.png`.
- Dates: `intl`. Money: `formatRupees(paise)` in `lib/date_utils.dart`. Always IST helpers from `lib/date_utils.dart`.
- Haptics: `lib/haptics.dart` → `haptics.lightClick()` etc. Confirm dialogs: `lib/confirm.dart` → `await confirm(context, message, title:, destructive:)`.
- Toast: `ref.read(toastProvider).success(title, [description])` / `.error` / `.info`.
- Colours: `final c = ref.watch(colorsProvider);` then `c.primary`, `c.mutedForeground`, … Tailwind hexes → `Palette.x[n]`.
  `'rgba(r,g,b,a)'` → `Color.fromRGBO(r,g,b,a)`. `${tint}1f` (hex alpha suffix) → `tint.withValues(alpha: 0.12)`.
- Text: `AppText('…', variant: TextVariant.heading, tone: TextTone.muted)`; variants display/title/heading/subheading/body/label/caption/small.
- Screen wrapper: `AppScreen(scroll: true, padded: true, onRefresh: data.refresh, child: …)`.
  `AppScreen(scroll: false, …)` when the screen renders its own `ListView.builder`. Route titles come from
  `Scaffold(appBar: AppBar(title: Text('…')))` — every non-tab screen builds its own AppBar with the RN header title.
  Tab screens (the 5 per role) use the shell `AppHeader` supplied by the router; they render body only.
- Data states: `DataState<T>(loading:, error:, data:, isEmpty:, empty:, onRetry:, builder: (d) => …)`, `LoadingState()`, `EmptyState(...)`, `ErrorState(...)`.
- Sheets: `showAppSheet(context, title:, builder:)` (bottom sheet) and `ConfirmDialog`. Select: `AppSelect<V>`, `Segmented<V>`.
- Buttons: `AppButton(title:, onPressed:, variant: ButtonVariant.primary|secondary|outline|ghost|destructive|success, size: ButtonSize.sm|md|lg, icon:, loading:, fullWidth:)`, `AppIconButton`.
- Inputs: `AppInput(label:, controller:, error:, hint:, left:, right:, required:, obscure:, multiline:, keyboardType:)`, `DateField`.
- Lists: `ListRow(title:, subtitle:, left:, right:, onTap:, badge:)`, `StatTile`, `StatGrid`, `Badge(label:, tone:)`, `Chip`.
- Cards: `AppCard(padded:, child:)`, `CardHeader`, `SectionHeader`, `Divider`, `RowLine` (RN `Row`), `KeyValue`.
- Motion: `Reveal`, `Stagger`, `Tap` (pressable scale), `Pulse`, `useCountUp`. Respect `motionScale` and reduced motion.
- Skeletons: `Skeleton`, `SkeletonCard`, `SkeletonList`, `SkeletonAttendance`, `SkeletonPayments`.
- Files: `lib/files.dart` (`openFile`, `openExternal`, `downloadAndShare`), `lib/downloads.dart`, `lib/upload.dart`, `lib/file_validation.dart`.
- Offline queue: `lib/offline_queue.dart` (`enqueue`, `flushOfflineQueue`, `getQueuedEntries`, `queueProvider`).
- Push: `lib/push.dart`. Biometrics: `lib/biometrics.dart`. UPI: `lib/upi_payment.dart`. WhatsApp: `lib/whatsapp.dart`.
- Never use `print` for user-facing flows; errors → toast + `captureException`.
- Every file: `flutter analyze` clean (no errors, no warnings you can fix). Use `const` where possible, `withValues(alpha:)`, no deprecated APIs.

## Style

- Match the RN visual spec: paddings from `Spacing`, radii from `Radii`, shadows from `Shadows`, font sizes from `FontSizes`, weights as in RN (`'700'` → `FontWeight.w700`).
- `gap: X` in RN column → `Column(spacing: X)` (Flutter 3.27+ supports `spacing`); rows likewise.
- `flexBasis: '46%'` grids → `Wrap` or `GridView` with 2 columns via `useLayout().tileColumns`.
- Safe areas: `SafeArea(top: false)` inside AppScreen; AppBar handles top.
- Keyboard: `AppScreen` wraps in scroll + `resizeToAvoidBottomInset`.
- Pull to refresh: `RefreshIndicator` inside AppScreen when `onRefresh` given; return the future so the spinner waits.
- Keep files focused; big RN screens (>800 lines) may split private widgets into `screens/<role>/<name>/` sub-files.
