#!/usr/bin/env zsh
set -euo pipefail

REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TMP_DIR="$(mktemp -d /tmp/mdwriter-tests.XXXXXX)"
trap 'rm -rf "$TMP_DIR"' EXIT

OUT_BIN="$TMP_DIR/mdwriter-tests"
MOD_CACHE="$TMP_DIR/module-cache"
mkdir -p "$MOD_CACHE"

swiftc \
  -swift-version 6 \
  -strict-concurrency=complete \
  -module-cache-path "$MOD_CACHE" \
  -parse-as-library \
  -framework AppKit \
  -framework SwiftUI \
  -framework Foundation \
  "$REPO_ROOT/MDWriter/App/AppTheme.swift" \
  "$REPO_ROOT/MDWriter/Features/Export/ExportStyle.swift" \
  "$REPO_ROOT/MDWriter/Core/Services/LLM/LLMProvider.swift" \
  "$REPO_ROOT/MDWriter/Core/Services/LLM/SSEParser.swift" \
  "$REPO_ROOT/MDWriter/Core/Services/ImageManager.swift" \
  "$REPO_ROOT/Tests/MDWriterInvariantTests.swift" \
  -o "$OUT_BIN"

"$OUT_BIN"
