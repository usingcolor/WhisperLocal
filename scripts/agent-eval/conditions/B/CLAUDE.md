# WhisperLocal

macOS menu-bar dictation app in Swift/SwiftUI (record → transcribe → polish → insert at cursor).

- The remotes here are public. Never push; commit on a local branch.
- Ask before anything that spends money or sends someone's own dictations to a provider (benchmark runs, judging).

## Build and verify

- The Xcode project is generated from `project.yml`. After adding or moving files run `xcodegen generate`; CI fails if the committed project differs.
- The test target includes `WhisperLocalTests/` by directory, but lists the app sources it compiles one by one in `project.yml`. A test that needs another app file must add it there.
- Repo rules: `python3 scripts/check-repo.py && python3 scripts/check-release.py`.
- Tests: `xcodebuild test -scheme PolishTests -destination 'platform=macOS,arch=arm64' -derivedDataPath build/DerivedData -skipPackagePluginValidation -skipMacroValidation CODE_SIGNING_ALLOWED=NO`
- Full app builds: add `ARCHS=arm64 ONLY_ACTIVE_ARCH=YES`. Apple Silicon only.

## Domain

- Two channels, one codebase: Release (`com.usingcolor.WhisperLocal`) and Dev (`com.usingcolor.WhisperLocal.dev`), split by `AppIdentity.isDevBuild`. Dev-only trials (volunteer sharing, related takes, term suggestions, window titles, the 5,000-take log) gate on it; changing Release behaviour must leave Dev's alone and vice versa.
- The README quotes numbers and defaults from code; `DocumentedBehaviourTests` fails when they disagree.
- Insertion quirks per app are hand-maintained lists in `WhisperLocal/Services/TextInserter.swift`. The polish prompt lives in `CleanupPrompt.swift`.
- In this shell `log` is a zsh builtin; use `/usr/bin/log show --info`.
