# Contributing to MDWriter

Thank you for contributing to MDWriter.

## Prerequisites

- macOS 14.0+
- Xcode with Swift 6.0+
- [Tuist](https://tuist.io) (version pinned in `.mise.toml`)
- [SwiftLint](https://github.com/realm/SwiftLint)

## Local Setup & Verification

```bash
git clone https://github.com/SteveShi/MDWriter.git
cd MDWriter
tuist generate --no-open
python3 scripts/check_repo_invariants.py
swiftlint lint --no-cache --strict
./scripts/run_unit_tests.sh
```

Dependencies are declared in `Project.swift` (`MDEditorKit`, `Sparkle`, `mcp-swift-sdk`).

## Pull Requests

1. Create a feature branch from `main`.
2. Ensure all invariant checks, SwiftLint, and Swift 6 unit tests pass.
3. Open a pull request against `main`.

## License

Contributions are licensed under [Mozilla Public License Version 2.0](LICENSE).
