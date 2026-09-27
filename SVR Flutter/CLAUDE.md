# SVR Flutter — agent rules

Read `CONVENTIONS.md` (module map + widget API contract) and `docs/PERFORMANCE_ARCHITECTURE.md` (device tiers,
`PerfBudget`, list/rebuild/isolate rules) before editing. Config: `--dart-define-from-file=env.json`.
Gate every change with `flutter analyze` (0 issues) and `flutter test` — prefer the `dart-flutter` MCP
tools below over the raw shell commands when they're available; they're faster and structured.

## Performance & optimization — peak priority

This is a native-mobile app judged on feel across Android Go to flagship. **Performance is not a
pass at the end — every widget, list, animation, and fetch is written against the budget from the
start.** `docs/PERFORMANCE_ARCHITECTURE.md` is the single source of truth; the rows below map its
sections (plus the official Flutter perf topics) to what's already built here — extend that system,
don't bypass it or add a parallel one.

| Perf topic | This repo | Rule |
|---|---|---|
| Overview / best practices | `PERFORMANCE_ARCHITECTURE.md` §1–2 — device-tier `PerfBudget` | Read before touching any widget that renders a list, image, shadow, or animation. |
| Impeller / rendering | §2 — `RepaintBoundary` on every `CustomPaint`/orb/chart, shadows dropped on `lite`, images decoded at `cacheWidthFor()` | Impeller is Flutter's default renderer; the expensive ops on it are blurs and offscreen layers — that's exactly what `PerfBudget` already gates. Never add a blur/shadow/gradient orb unconditionally. |
| App size / deferred components | Single APK/AAB today (`flutter_launcher_icons` in `pubspec.yaml`) | No deferred-components split yet — if a feature adds heavy assets or a rarely-used native lib, raise deferred loading before shipping it in the base module, don't just add it. |
| Rendering performance | §2–3 — lists, rebuilds, `RepaintBoundary` | `ListView.builder`/`SliverList` + budget `cacheExtent`, `addAutomaticKeepAlives: false`; row-local state so one toggle doesn't rebuild the list. |
| Profiling / metrics | [test/perf_regression_test.dart](test/perf_regression_test.dart) is the regression guard (disk cache, in-flight dedup, memoised text styles) — keep it green and extend it when you touch those paths; for live profiling, attach via `dtd` then use `widget_inspector`/`get_runtime_errors` (DevTools timeline) | A perf-sensitive change without a regression-test touch is unfinished. |
| Concurrency & isolates | §4, `lib/lib/isolates.dart` — `decodeJson`/`runHeavy` past the size threshold | Never parse/sort/build a large payload on the UI isolate; route it through `lib/lib/isolates.dart`. |
| Web profiling | N/A — mobile-only app, no web target | Skip. |

## Official Flutter rules (flutter/agent-plugins)

### Proactive Flutter Hot Reload Rule

Whenever you edit or modify any `.dart` file under `lib/` in this project:

1. **When to Skip**:
   - **Files Outside `lib/`**: Only trigger hot reload or hot restart for edits under `lib/`. Do not trigger when modifying files in other directories (e.g., `test/**`, `integration_test/**`, `benchmark/**`, `test_driver/**` or `example/**`).
   - **Comments & Documentation**: Do not trigger hot reload or hot restart when changes only affect comments, docstrings, or whitespace.

2. **Discover & Connect**:
   - Discover active running application instances using the `dtd` MCP Tool (or `list_running_apps` / `vm_service`) from the Dart MCP server.

3. **Trigger Hot Reload / Hot Restart**:
   - Execute the `hot_reload` MCP tool immediately after making changes to UI widgets (including `build` methods of stateful widgets) or simple methods.
   - Execute the `hot_restart` MCP tool if fundamental logic, state initialization (e.g., `initState`), global/static state, or `main()` was modified.

## Dart & Flutter MCP server (`dart-flutter` plugin)

The plugin is installed; its tools connect to a **running** app instance (see hot reload rule above)
or the SDK directly. Reach for these before shelling out:

| Need | Tool | Notes |
|---|---|---|
| Analyzer errors/warnings | `analyze_files` | Run on changed files before calling a task done. |
| Symbol definition/signature/docs | `lsp` | Faster than grepping `.dart` files for a declaration. |
| Running-app state, errors, widget tree | `dtd`, `get_runtime_errors`, `widget_inspector` | Only works while a debug session is attached. |
| Format code | `dart format` via `pub` tool or shell | Run before commit. |
| Add/upgrade/resolve a dependency | `pub` (search/add/get) | Then re-check `pubspec.yaml` against `flutter_lints`/analyzer. |
| Find a package on pub.dev | `pub_dev_search` | Before adding a new dependency — check it's maintained and null-safe. |
| Read a dependency's source (incl. examples/tests) | `read_package_uris` (`package:` and `package-root:` URIs), `rip_grep_packages` | Use before assuming an API shape; don't guess a plugin's surface. |
| Widget/golden preview without a device | `flutter_driver_command` or `flutter-add-widget-preview` skill | For quick visual iteration on one widget. |

## Topic → skill / convention map

Official Flutter/Dart skills (`dart-flutter:*`) cover the mechanics of each area below; this repo's own
docs are the source of truth for *how we do it here* — read the referenced doc/file before writing code,
don't reinvent a pattern the skill suggests generically.

| Area | This repo's pattern | Skill to reach for on new/tricky work |
|---|---|---|
| Widget catalog | `lib/ui/*.dart` — `AppButton`, `AppInput`, `AppCard`, `ListRow`, `DataState`, etc. (full contract in `CONVENTIONS.md`) | — reuse existing widgets first; only add a new one if the RN source has no equivalent |
| Layout | `useLayout()` breakpoints (`isSmall`/`isTablet`/`isWide`/`windowClass`), `AppScreen(padded:, scroll:)` | `flutter-fix-layout-issues` (overflow/constraint errors) |
| Adaptive & responsive design | `PERFORMANCE_ARCHITECTURE.md` §7 (columns, `tileColumns`, `contentMaxWidth`, text-scale clamp to 1.6×); test at 320×568, 360×780, 800×1280 | `flutter-build-responsive-layout` |
| Design & theming | `theme/theme.dart` — `Palette`, `Spacing`, `Radii`, `FontSizes`, `Shadows`, `colorsProvider`; match the RN visual spec exactly, don't freelance | `frontend-design` skill only for genuinely new UI with no RN equivalent |
| Interactivity | `hooks_riverpod` + `flutter_hooks` (`HookConsumerWidget`, `useState/useEffect/useMemoized/useCallback`) | `dart-use-pattern-matching`, `dart-use-primary-constructors` for cleaner state/model code |
| Assets & media | `assets/` dirs declared in `pubspec.yaml`; `Image.asset`/`CachedNetworkImage`; decode at `cacheWidthFor()` per `PERFORMANCE_ARCHITECTURE.md` §2 | — |
| Navigation & routing | `go_router`; routes **are** web paths; `navigation/role_nav.dart` maps role → tabs/root | `flutter-setup-declarative-routing` when adding a genuinely new route shape |
| Animations & transitions | `lib/ui/motion.dart` (`Reveal`/`Stagger`/`Tap`/`Pulse`) — always gated on `perfProvider`/`motionScale`, never a bare `AnimationController` for decoration | — |
| Accessibility | `kTouchTarget` min hit-area, text-scale clamp already enforced app-wide; add `Semantics`/labels on icon-only buttons | `flutter-add-widget-test` (pump at the 3 test sizes); the official `flutter_a11y_agent` is Antigravity-only, not available here — do audits manually |
| Internationalization | `intl` (dates via `lib/date_utils.dart`, IST helpers) — app is not yet multi-locale | `flutter-setup-localization` if/when a second locale is added |
| Data & backend | `supabase_flutter` — `core/supabase.dart`, models with `fromJson`/`toJson`, realtime via `.channel().onPostgresChanges()` | `flutter-implement-json-serialization`, `flutter-use-http-package`; consult the `supabase` skill for RLS/schema/Realtime questions |
| App architecture | Riverpod providers + hooks, feature folders under `lib/screens/<role>/`; `hooks/use_async_data.dart` is the shared fetch/cache/refetch primitive | `flutter-apply-architecture-best-practices` before introducing a new cross-cutting pattern |
| Platform integration | `firebase_messaging`/`local_auth`/`webview_flutter`/`workmanager` already wired; native platform files under `android/`, `ios/` | `dart-setup-ffi-assets`, `dart-use-ffigen` only if a genuine native binding is needed |
| Packages & plugins | Every dep pinned in `pubspec.yaml`; use `pub_dev_search` before adding one, prefer an already-installed dep (ladder rung 5) | `dart-resolve-package-conflicts` on version solve failures |
| Testing & debugging | `test/` unit/widget tests, `flutter_test`; `dart-mcp` `get_runtime_errors`/`widget_inspector` while a debug session is live | `flutter-add-widget-test`, `flutter-add-integration-test`, `dart-add-unit-test`, `dart-generate-test-mocks`, `dart-collect-coverage`, `dart-fix-runtime-errors` |
| Performance & optimization | see **Performance & optimization — peak priority** section above (this is the top-priority gate, not just another topic) | — |
| Deployment | `flutter_launcher_icons` config in `pubspec.yaml`; signing via `android/key.properties`/`upload.keystore` (git-ignored); build with `--dart-define-from-file=env.json` | — |
| Add to an existing app | N/A — this is the whole app | — |

Package-vendored skills (`dart run skills@ get`) are the user's call, same as CodeGraph indexing — don't run it
unprompted, but mention it if a dependency's own skill would clearly help.

## Project rules

- Never change user-visible behaviour, copy, Supabase queries or API routes without checking the RN reference in `../../svr-tuition-mobile/src`.
- Performance is peak priority (see section above): decorative work (orbs, glows, pulses, shadows, ripples, stagger) must gate on `ref.watch(perfProvider)`; long lists use `ListView.builder` + budget `cacheExtent`; heavy parsing goes through `lib/lib/isolates.dart`; a change that regresses a device-tier budget or `perf_regression_test.dart` is not done, even if functionally correct.
- Secrets live only in `env.json`, `android/key.properties`, `android/upload.keystore`, `android/app/google-services.json` (all git-ignored). Never inline them.
