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
  -framework CryptoKit \
  -framework SwiftUI \
  -framework Foundation \
  "$REPO_ROOT/MDWriterInferenceShared/MDWriterInferenceProtocol.swift" \
  "$REPO_ROOT/MDWriter/App/AppTheme.swift" \
  "$REPO_ROOT/MDWriter/Features/AI/AppleIntelligenceAvailability.swift" \
  "$REPO_ROOT/MDWriter/Features/Export/ExportStyle.swift" \
  "$REPO_ROOT/MDWriter/Core/Services/LLM/LLMProvider.swift" \
  "$REPO_ROOT/MDWriter/Core/Services/LLM/SSEParser.swift" \
  "$REPO_ROOT/MDWriter/Core/Services/LLM/OpenAIClient.swift" \
  "$REPO_ROOT/MDWriter/Core/Services/LLM/BuiltInInferenceClient.swift" \
  "$REPO_ROOT/MDWriter/Core/Services/LLM/LocalModelManager.swift" \
  "$REPO_ROOT/MDWriter/Core/Services/ImageManager.swift" \
  "$REPO_ROOT/MDWriter/Core/Services/CryptoManager.swift" \
  "$REPO_ROOT/MDWriter/Core/Services/Sync/SyncModels.swift" \
  "$REPO_ROOT/MDWriter/Core/Services/Sync/CloudFolderSyncProvider.swift" \
  "$REPO_ROOT/MDWriter/Core/Services/Sync/WebDAVSyncProvider.swift" \
  "$REPO_ROOT/MDWriter/Core/Services/Sync/S3SyncProvider.swift" \
  "$REPO_ROOT/MDWriter/Core/Services/Sync/DropboxAPISyncProvider.swift" \
  "$REPO_ROOT/MDWriter/Features/Backup/BackupModels.swift" \
  "$REPO_ROOT/MDWriter/Core/Services/Sync/GitSyncProvider.swift" \
  "$REPO_ROOT/MDWriter/Features/Library/NoteSummaryFormatter.swift" \
  "$REPO_ROOT/Tests/MDWriterInvariantTests.swift" \
  -o "$OUT_BIN"

"$OUT_BIN"
