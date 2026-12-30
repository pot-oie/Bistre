# Bistre Project Rules

## Development & Release Workflow

1. **Decouple commits from releases**:
   - Treat individual fixes and incremental improvements as part of the next minor/patch batch, **not** standalone releases.
   - During development and on-device verification:
     - Edit code and build locally (`swift build` or local packaging for testing) without modifying version numbers in `Resources/Info.plist`.
     - Do **not** create `v*` git tags or trigger GitHub Releases after lightweight edits.
     - Wait for user verification before committing or pushing code; when pushing during a development cycle, push code commits only (no tags, no release bump).
2. **Batch releases only on explicit user instruction**:
   - Only bump `CFBundleShortVersionString` / `CFBundleVersion` in `Resources/Info.plist`, create a release commit, and tag/push a `v*` release when the user explicitly requests a release/tag after accumulating a batch of verified changes.

## Documentation Sync

- Whenever adding, removing, or modifying user-facing features, settings, menus, shortcuts, modules, or architecture contracts, **synchronously update all 4 documentation files** in the same change:
  - `README.md` (default Chinese) & `README.en.md` (English)
  - `docs/ARCHITECTURE.md` & `docs/ARCHITECTURE.zh-CN.md`
