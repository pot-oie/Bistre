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

### Local development alongside active generations

- **Use the offline Dev bundle by default**: Build with `./Scripts/bundle.sh` and open `dist/Bistre Dev.app` by absolute path. This Debug build uses a dedicated bundle ID (`dev.bistre.invoke.dev`), temporary settings, and memory-only logs, and should stay strictly scoped to offline UI preview without touching production services, system status items, global shortcuts, login items, or updates.
- **Always launch `.app` bundles via Launch Services**: Start packaged apps through Finder or `/usr/bin/open "$PWD/dist/Bistre Dev.app"` so macOS assigns the app its own responsible process and menu bar attribution (directly executing `Contents/MacOS/*` inherits the caller's TCC/Control Center identity even under a temporary `HOME`). Before interacting with a running instance, verify its exact executable path and bundle ID rather than matching by name or spawning extra copies.
- **Check Control Center attribution first for missing status icons**: When a menu bar icon disappears, inspect Control Center's attribution and blocking logs before changing code or system preferences; see the [menu bar troubleshooting notes](docs/architecture/build-and-compat.md#menu-bar-attribution).
- **Respect active InvokeAI generations**: Prefer small incremental builds (with `BISTRE_BUILD_JOBS=1` when resources are busy), keep the user's running production app, queue, and workspace untouched, and quit only the Dev instance you started before rebuilding its bundle.
- **Isolate production-candidate verification**: `./Scripts/bundle.sh release` stages `dist/Bistre.app` with the real bundle ID (`dev.bistre.invoke`). Integration checks should run in an isolated user account or after the active production session has safely closed, keeping only one production instance running at a time.
- **Keep GitHub Releases and local installs separate**: Report the locally installed version alongside any release. Routine upgrades should use Sparkle; replace `/Applications/Bistre.app` only on explicit user request after generation and the current session have ended, then verify the installed path, version, menu bar icon, and global hotkey.

## Periodic Red-Team Audit

- Follow [docs/AUDIT.md](docs/AUDIT.md). Run a full review every 3–5 completed development batches and before a Minor release. Count each cohesive batch once, regardless of commit count. Combine overlapping reviews.
- Review the affected boundaries after changes to process ownership, authentication, configuration writes, backups or upgrades, and after significant upstream InvokeAI changes. Honor user-requested scope at any time.
- Default to read-only review. Challenge prior design decisions, including AI-authored code. Separate reproduced behavior, code evidence, conditional risks and design judgments. Verify upstream assumptions against the matching version and support performance claims with measurements.
- Report severity, evidence, impact, suggested fixes and acceptance criteria separately from implementation. A review may find no actionable issues. Audit findings alone do not authorize changes, commits or releases.

## Documentation Sync

- **Public bilingual entry points** (update when user-facing capabilities, installation steps, shortcuts, or doc links change):
  - `README.md` (default English) & `README.zh-CN.md` (Chinese)
  - **README positioning**: Keep both READMEs concise, scannable, and user-facing—lead with benefits, setup, and shortcuts. Do **not** dump implementation details (internal APIs, env vars, buffer/polling parameters, defensive edge cases), dev-only flags, directory trees, or changelog bullets into the README; put those in `docs/architecture/` or release notes and link to them.
- **Internal single-language Chinese engineering docs** (update the matching document when architecture, modules, contracts, or build/release policies change):
  - `docs/ARCHITECTURE.md`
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
2. **Cohesion and ownership**:
   - Around 500 lines in a coordinator or mixed-purpose utility is a prompt to review responsibilities. Exclude HTML templates. Line count alone never requires a split, fails a review or determines severity.
   - Review a type together with its extensions. Keep related private views, layout and event handling together when that makes the flow easier to follow. Keep each mutable state and its synchronization under one clear owner.
   - Extract a distinct responsibility when it has an independent lifecycle, changes for a different reason, or isolates testable pure logic. Keep orchestration in `AppCoordinator` and give independent multi-step flows such as installation their own owner. Prefer the smallest useful change. Avoid pass-through wrappers, protocols, extra files or compressed formatting solely to meet a line target.
3. **Consistent concurrency protection**:
   - Any mutable state accessed across main/background/handler threads (process handles, flags, buffers) must be guarded consistently by the same lock or serial queue.

