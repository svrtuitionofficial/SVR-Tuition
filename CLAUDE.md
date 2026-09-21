# SVR Flutter — agent rules

Read `CONVENTIONS.md` (module map + widget API contract) and `docs/PERFORMANCE_ARCHITECTURE.md` (device tiers,
`PerfBudget`, list/rebuild/isolate rules) before editing. Config: `--dart-define-from-file=env.json`.
Gate every change with `flutter analyze` (0 issues) and `flutter test`.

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

## Project rules

- Never change user-visible behaviour, copy, Supabase queries or API routes without checking the RN reference in `../../svr-tuition-mobile/src`.
- Decorative work (orbs, glows, pulses, shadows, ripples, stagger) must gate on `ref.watch(perfProvider)`; long lists use `ListView.builder` + budget `cacheExtent`; heavy parsing goes through `lib/lib/isolates.dart`.
- Secrets live only in `env.json`, `android/key.properties`, `android/upload.keystore`, `android/app/google-services.json` (all git-ignored). Never inline them.
