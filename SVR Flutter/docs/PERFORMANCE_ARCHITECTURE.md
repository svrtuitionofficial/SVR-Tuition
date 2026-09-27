# Adaptive performance architecture

One rule: **the phone tells the app what it can afford; every decorative or expensive thing asks first.**

## 1. Device profile → performance level → budget

`lib/lib/device_profile.dart`

| Input (read once at start, some live) | Source |
|---|---|
| RAM, low-RAM flag, CPU cores, OS version | `device_info_plus`, `Platform.numberOfProcessors` |
| Display refresh rate, tablet (shortest side ≥ 600 dp) | `PlatformDispatcher.views.first.display` |
| Battery saver / Low Power Mode (**live**, re-checked on battery events + every 2 min) | `battery_plus` |
| OS "Reduce motion" (**live**) | `accessibilityFeatures.disableAnimations` |

Level: `ultra` (≥8 GB, ≥8 cores, ≥90 Hz) · `high` (≥6 GB) · `balanced` (3–6 GB) · `lite` (<3 GB, Android Go, or any level while battery saver is on, capped at lite).

`PerfBudget` per level:

| Knob | ultra | high | balanced | lite |
|---|---|---|---|---|
| motionScale (durations, stagger) | 1 | 1 | 0.8 | 0.55 (0 when reduce-motion) |
| staggerLimit (entrance animations) | 30 | 24 | 12 | 5 |
| decorativeMotion (orbs, pulses, glows) | on | on | on | **off (static/omitted)** |
| shadows / ripples | on | on | on | **off (hairline borders)** |
| image cache | 200 MB / 1500 | 120 MB / 1000 | 60 MB / 500 | 24 MB / 150 |
| image decode scale (× logical px) | 2 | 2 | 1.5 | 1 |
| list page / cacheExtent | 80 / 1000 px | 60 / 800 | 40 / 500 | 20 / 250 |
| download concurrency | 6 | 6 | 4 | 2 |
| realtime events/s, presence broadcast | 20, on | 15, on | 10, on | 5, **off** |
| prefetch | on | on | off | off |
| isolate JSON threshold | 256 KB | 128 KB | 64 KB | 32 KB |

Access: `ref.watch(perfProvider)` in widgets (live), `perfBudget` in plain Dart. The older `deviceTier`, `motionScale`, `staggerLimit`, `listPageSize`, `listCacheExtent`, `downloadConcurrency` getters now derive from the budget, so every existing call site inherits battery-saver and reduce-motion behaviour.

## 2. Rendering rules

- `Reveal`/`Stagger`/`Tap`/`Pulse` (`lib/ui/motion.dart`) read the budget: durations scale, loops stop entirely when decorative motion is off, ripples/haptics gate on the budget.
- Every `CustomPaint`, orb, chart and decorated list row sits in a `RepaintBoundary`; static frame (no `AnimationController`) when decorative motion is off; purely decorative blurred/gradient orbs are omitted on `lite` while keeping their layout box.
- Cards drop `BoxShadow` on `lite` (Skia/Impeller blur is the single most expensive fill on Mali-400-class GPUs).
- Remote images decode at `cacheWidthFor(context, logicalWidth)` so a 100-avatar admin list never holds full-size bitmaps.
- `ImageCache` is sized at startup from the budget (Flutter's default is 100 MB regardless of device).

## 3. Lists and rebuilds

- Anything that can exceed ~30 rows is `ListView.builder`/`SliverList` with `cacheExtent` from the budget, `addAutomaticKeepAlives: false`, `itemExtent`/`prototypeItem` when rows are uniform; card-embedded lists use `useWindowed` + `ShowMore` (page size from the budget).
- Filtering/sorting is `useMemoized` on `[items, query, filter]`; timers and counters update only their own text (`ValueListenableBuilder`); attendance/marks rows own their state so a toggle rebuilds one row.

## 4. CPU off the UI thread

`lib/lib/isolates.dart`: `decodeJson(text)` and `runHeavy(fn, size:)` move JSON decoding, CSV/ICS/report building, quiz-paste parsing and large sorts to `Isolate.run` once the input crosses the budget threshold (spawning costs ~1–2 ms, so small inputs stay inline).

## 5. Startup

`main.dart`: storage → device tier/profile → Supabase → **first frame** → push + background sync (deferred with `addPostFrameCallback`). Android 12+ system splash matches the brand; nothing network-bound blocks the first paint. Session and profile hydrate from cache so a signed-in user sees their dashboard offline.

## 6. Network and battery

- 30 s cap on every Supabase/API request (storage uploads exempt), GET retry with jittered backoff, HTML-response detection, offline read cache (memory LRU + SharedPreferences, 14-day prune) and an offline write queue replayed on foreground and by WorkManager/BGTaskScheduler every 30 min.
- Realtime: events-per-second from the budget; channels rejoin on resume; token auto-refresh pauses while backgrounded; presence heartbeat off on `lite`.
- Battery saver drops one level live (animations shorten, orbs freeze, presence stops) without any user-visible feature loss.

## 7. Layout

`useLayout()`: `isSmall` (<360 dp), `isTablet` (shortest side ≥600), `isWide` (≥900), `windowClass` (Material 3 compact/medium/expanded), `columns`, `tileColumns`, `contentMaxWidth` (760 on tablets, centred by `AppScreen`), `gutter`. Text scale is clamped at 1.6× app-wide; rows/chips/inputs use min-heights so 200 % system fonts never clip. Widget tests pump representative subtrees at 320×568 @1.6×, 360×780 and 800×1280 and fail on overflow.

## 8. Platform floors

- Android: minSdk 24 (Android 7), targets latest; Android Go phones land on `lite`. Predictive back and RTL enabled.
- iOS: 13.0 (iPhone 6s / SE 1st gen and newer). iPhone 6 / 6 Plus end at iOS 12.5 and cannot run any current Flutter (or RN) build.
