# WhisperLocal

- The remotes here are public. Never push; commit on a local branch.
- Ask before anything that spends money or sends someone's own dictations to a provider (benchmark runs, judging).
- After adding or moving files: `xcodegen generate` (CI fails if the committed project differs).
- Verify: `python3 scripts/check-repo.py && python3 scripts/check-release.py`, then
  `xcodebuild test -scheme PolishTests -destination 'platform=macOS,arch=arm64' -derivedDataPath build/DerivedData -skipPackagePluginValidation -skipMacroValidation CODE_SIGNING_ALLOWED=NO`
