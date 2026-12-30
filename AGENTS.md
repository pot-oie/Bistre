# Bistre Project Rules

## Performance-First Mandate (Highest Priority)

Bistre is a native macOS companion shell for local InvokeAI workloads that saturate Apple Silicon unified memory and GPU/CPU. **Never compete with InvokeAI for CPU, memory, or battery**:

1. **Zero idle waste**: Hidden UI surfaces (closed console panel, closed menu bar dropdown, background main window) must not perform live text layout, frequent redraws, or heavy system sampling. Background timers must use adaptive backoff when idle and set `Timer.tolerance`.
2. **Never block the main thread**: Synchronous subprocesses (`lsof`, `pkill`, `python`), process-tree inspection, and disk I/O must run off the main thread (`.utility` / `.userInitiated` queues).
3. **Bounded memory everywhere**: Log buffers, `NSTextView` storage, and caches must enforce hard upper bounds so memory never grows unboundedly over multi-day runs. Destroy transient views (e.g., splash `WKWebView`) immediately after use.
4. **Minimal syscalls & redraws**: Prefer targeted kernel queries (e.g., `proc_listchildpids` over scanning `PROC_ALL_PIDS`) and frame-cached status icons over repeated per-frame vector rasterization.

## Development & Release Workflow

1. **Decouple commits from releases**:
   - Treat individual fixes and incremental improvements as part of the next minor/patch batch, **not** standalone releases.
   - During development and on-device verification:
     - Edit code and build locally (`swift build` or local packaging for testing) without modifying version numbers in `Resources/Info.plist`.
     - Do **not** create `v*` git tags or trigger GitHub Releases after lightweight edits.
     - Wait for user verification before committing or pushing code; when pushing during a development cycle, push code commits only (no tags, no release bump).
2. **Strict SemVer & batch release cadence**:
   - **Patch (`X.Y.Z`)**: Default choice for bug fixes, perf tuning, copy unification, UI polish, and small incremental improvements.
   - **Minor (`X.Y.0`)**: High bar — only for complete milestone batches combining cohesive new capabilities.
   - **Major (`X.0.0`)**: Breaking/generational changes only (e.g., macOS minimum bump).
   - Keep `CFBundleShortVersionString` and `CFBundleVersion` identical (`X.Y.Z`, matching `vX.Y.Z` tag). Never publish pre-releases that pollute `appcast.xml`.
   - Only bump `Resources/Info.plist`, create a release commit, and tag/push a `v*` release when explicitly requested by the user.

## Documentation Sync

- **Public bilingual overviews** (update when user-facing features, settings, menus, shortcuts, or top-level architecture change):
  - `README.md` (default Chinese) & `README.en.md` (English)
  - `docs/ARCHITECTURE.md` & `docs/ARCHITECTURE.zh-CN.md`
- **Internal single-language architecture specs** (update the matching topic file when modules, contracts, or build/release policies change):
  - `docs/architecture/modules.md`
  - `docs/architecture/contracts.md`
  - `docs/architecture/build-and-compat.md`

## Roadmap Discipline (`docs/ROADMAP.md`)

- Keep `docs/ROADMAP.md` as a concise, rolling **"Next Up" queue** (typically 3–6 items planned for the next 1–2 release batches), each briefly stating current state and intended direction.
- Avoid turning `docs/ROADMAP.md` into an unbounded wishlist or changelog archive: once an item is verified and released, **remove it from `docs/ROADMAP.md`** (git history and GitHub Releases serve as the historical archive).

## Testing Discipline (Lean & Context-Friendly)

1. **Test pure logic only — no UI tests, no Mock hell**:
   - Write unit tests only for deterministic, side-effect-free logic in `BistreCore` (parsers, version comparison, ring buffer, config/env derivation, state transitions).
   - Extract parsing/formatting logic into pure functions instead of introducing protocols/mocks solely for testing.
   - Do **not** write unit tests for AppKit UI, WKWebView/JS bridges, real subprocesses, real network calls, or trivial getters/setters.
2. **Table-driven & sub-second budget**:
   - Consolidate input edge cases into table-driven tests rather than creating dozens of repetitive test methods.
   - Unit tests must perform zero network I/O, zero `sleep`, and complete in **< 1 second** total.
3. **Targeted runs during development**:
   - After local edits, run only the affected test suite: `swift test --filter <SuiteName>` (or skip tests and run `swift build` if only UI/HTML changed).
   - Run the full `swift test` only before committing multi-module `BistreCore` changes or preparing a release. Keep test output concise so passed test logs do not pollute context.

## Visual & UI Design Guardrails

- Follow [docs/DESIGN.md](docs/DESIGN.md) ("Sparkle / Native macOS Whitespace" style anchored by `OnboardingPageHTML` and `LoadingPageHTML`) for all new or updated windows, panels, menus, and inline HTML pages: generous whitespace, native controls, single Bistre ink accent (`#b56d3d`), no emoji in menus, and adaptive dark/light colors.

## Architecture Guardrails

1. **Keep `BistreCore` UI-free**:
   - Modules under `Sources/BistreCore` must never import `AppKit`/`Cocoa` or present `NSAlert`/`NSOpenPanel`. Return structured results to `App/` or `UI/`.
2. **File size & cohesion check**:
   - Avoid growing `AppCoordinator` or utility grab-bags beyond ~500 lines (excluding HTML templates). When adding a new multi-step user flow (e.g., install/upgrade wizards, menus), place it in a dedicated helper rather than appending to `AppCoordinator`.
3. **Consistent concurrency protection**:
   - Any mutable state accessed across main/background/handler threads (process handles, flags, buffers) must be guarded consistently by the same lock or serial queue.

