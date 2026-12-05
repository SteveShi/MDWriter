# MDWriter

Reply to the user in Chinese.

## Commands

- Generate project: `tuist generate --no-open`
- Verify invariants: `python3 scripts/check_repo_invariants.py`
- Lint: `swiftlint lint --no-cache --strict`
- Unit tests: `./scripts/run_unit_tests.sh`

## Boundaries

- Edit `Project.swift`; never hand-edit generated `MDWriter.xcodeproj` or `MDWriter.xcworkspace`.
- Do not modify `.github/workflows/release.yml` version extraction, changelog splitting, or Sparkle signing without an explicit request.
