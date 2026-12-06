#!/usr/bin/env python3
"""Executable repository invariant verifier for MDWriter.

Replaces prose rules that can be checked mechanically:
- Tuist Project.swift settings (Swift 6.0, strict concurrency, macOS 14.0)
- Zero stale project.yml / xcodegen references in active docs & workflows
- Release workflow guardrails (.github/workflows/release.yml)
- Version & bilingual CHANGELOG.md parity with Project.swift
- Localizable.xcstrings JSON validity & literal key zh-Hans coverage
- SwiftData @Model boundary (MDWriter/Core/Models/ only)
- WhatsNew menu placement (Help menu only, never About/appInfo)
- ImageManager path-traversal & canonical whitelist guard
- Website editorial design tokens & ExportStyle decoupling
- Shell script strict mode (set -euo pipefail)
- Repository hygiene (no tracked logs or hardcoded /Users/<name> paths)
"""

from __future__ import annotations

import glob
import json
import os
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent


class CheckFailure(Exception):
    pass


def git_tracked_files() -> list[str]:
    out = subprocess.check_output(
        ["git", "-C", str(ROOT), "--no-optional-locks", "ls-files"],
        text=True,
    )
    return [line for line in out.splitlines() if line]


def check_tuist_project_spec() -> None:
    project_swift = ROOT / "Project.swift"
    if not project_swift.exists():
        raise CheckFailure("Project.swift is missing")
    if (ROOT / "project.yml").exists():
        raise CheckFailure("Stale project.yml exists; Project.swift is the sole manifest")

    text = project_swift.read_text(encoding="utf-8")
    required_snippets = [
        '"SWIFT_VERSION": "6.0"',
        '"SWIFT_STRICT_CONCURRENCY": "complete"',
        '.macOS("14.0")',
    ]
    for snippet in required_snippets:
        if snippet not in text:
            raise CheckFailure(f"Project.swift missing required setting: {snippet}")

    # Check active docs & workflows for stale XcodeGen / project.yml instructions.
    scan_targets = [
        ROOT / "AGENTS.md",
        ROOT / "CONTRIBUTING.md",
        ROOT / ".github/workflows/release.yml",
        ROOT / ".github/workflows/ci.yml",
    ]
    for target in scan_targets:
        if not target.exists():
            continue
        content = target.read_text(encoding="utf-8")
        if re.search(r"\b(xcodegen|project\.yml)\b", content, re.IGNORECASE):
            raise CheckFailure(
                f"{target.relative_to(ROOT)} references stale XcodeGen/project.yml (use Tuist Project.swift)"
            )


def check_release_workflow_guardrails() -> None:
    wf = ROOT / ".github/workflows/release.yml"
    if not wf.exists():
        raise CheckFailure(".github/workflows/release.yml is missing")
    text = wf.read_text(encoding="utf-8")
    required = [
        "Extract Version from Changelog",
        "Extract Release Notes (en & zh)",
        "tr -dc 'A-Za-z0-9+/='",
        "DYLD_FRAMEWORK_PATH",
        "--ed-key-file -",
        "generate_appcast",
        "tuist generate --no-open",
    ]
    for token in required:
        if token not in text:
            raise CheckFailure(
                f".github/workflows/release.yml missing protected release guardrail: {token!r}"
            )


def check_version_and_changelog_sync() -> None:
    project_text = (ROOT / "Project.swift").read_text(encoding="utf-8")
    m_ver = re.search(r'"MARKETING_VERSION"\s*:\s*"([^"]+)"', project_text)
    m_build = re.search(r'"CURRENT_PROJECT_VERSION"\s*:\s*"([^"]+)"', project_text)
    if not m_ver:
        raise CheckFailure("Project.swift missing MARKETING_VERSION")
    if not m_build or not m_build.group(1).isdigit():
        raise CheckFailure("Project.swift missing numeric CURRENT_PROJECT_VERSION")
    marketing_version = m_ver.group(1)

    changelog = (ROOT / "CHANGELOG.md").read_text(encoding="utf-8")
    versions = re.findall(r"^## \[([^\]]+)\]", changelog, flags=re.MULTILINE)
    if not versions:
        raise CheckFailure("CHANGELOG.md has no '## [version]' heading")
    top_version = versions[0]
    if top_version != marketing_version:
        raise CheckFailure(
            f"Version mismatch: Project.swift MARKETING_VERSION={marketing_version} != CHANGELOG.md top={top_version}"
        )

    # Validate release.yml extraction contract on the latest section.
    section_match = re.search(
        rf"^## \[{re.escape(top_version)}\].*?\n(.*?)(?=^## \[|\Z)",
        changelog,
        flags=re.MULTILINE | re.DOTALL,
    )
    if not section_match:
        raise CheckFailure(f"Could not extract CHANGELOG.md section for {top_version}")
    section = section_match.group(1)
    if "### Chinese" not in section:
        raise CheckFailure(f"CHANGELOG.md [{top_version}] missing '### Chinese' bilingual split")
    en_part, zh_part = section.split("### Chinese", 1)
    if len(en_part.strip()) < 20:
        raise CheckFailure(f"CHANGELOG.md [{top_version}] English release notes appear empty")
    if len(zh_part.strip()) < 20:
        raise CheckFailure(f"CHANGELOG.md [{top_version}] Chinese release notes appear empty")
    if "---" not in en_part:
        raise CheckFailure(f"CHANGELOG.md [{top_version}] missing '---' separator before '### Chinese'")


def unescape_swift_string(raw: str) -> str:
    return (
        raw.replace(r"\\", "\\")
        .replace(r"\"", '"')
        .replace(r"\n", "\n")
        .replace(r"\t", "\t")
    )


def check_localization_integrity() -> None:
    xc_path = ROOT / "MDWriter/Resources/Localizable.xcstrings"
    try:
        data = json.loads(xc_path.read_text(encoding="utf-8"))
    except Exception as exc:
        raise CheckFailure(f"Invalid Localizable.xcstrings JSON: {exc}") from exc

    strings = data.get("strings")
    if not isinstance(strings, dict) or not strings:
        raise CheckFailure("Localizable.xcstrings missing 'strings' dictionary")

    keys = list(strings.keys())
    if keys != sorted(keys):
        raise CheckFailure("Localizable.xcstrings keys must remain alphabetically sorted")

    pat = re.compile(
        r'(?:String\s*\(\s*localized:\s*|LocalizedStringKey\s*\(\s*)"((?:[^"\\]|\\.)*)"'
    )
    missing: list[str] = []
    missing_zh: list[str] = []

    for swift_file in sorted((ROOT / "MDWriter").rglob("*.swift")):
        content = swift_file.read_text(encoding="utf-8")
        rel = swift_file.relative_to(ROOT)
        for match in pat.finditer(content):
            raw = match.group(1)
            if r"\(" in raw:
                continue
            key = unescape_swift_string(raw)
            if key not in strings:
                missing.append(f"{rel}: {key!r}")
            else:
                zh = (
                    strings[key]
                    .get("localizations", {})
                    .get("zh-Hans", {})
                    .get("stringUnit", {})
                    .get("value", "")
                )
                if not zh:
                    missing_zh.append(f"{rel}: {key!r}")

    if missing:
        raise CheckFailure(
            "Localized keys missing from Localizable.xcstrings:\n  - "
            + "\n  - ".join(missing[:20])
        )
    if missing_zh:
        raise CheckFailure(
            "Localized keys missing zh-Hans translation:\n  - "
            + "\n  - ".join(missing_zh[:20])
        )


def check_swiftdata_model_boundary() -> None:
    allowed_dir = ROOT / "MDWriter/Core/Models"
    violations: list[str] = []
    for swift_file in sorted((ROOT / "MDWriter").rglob("*.swift")):
        text = swift_file.read_text(encoding="utf-8")
        if re.search(r"^\s*@Model\b", text, flags=re.MULTILINE):
            if allowed_dir not in swift_file.parents:
                violations.append(str(swift_file.relative_to(ROOT)))
    if violations:
        raise CheckFailure(
            "SwiftData @Model declarations must live in MDWriter/Core/Models/: "
            + ", ".join(violations)
        )


def extract_brace_blocks(text: str, header_pattern: str) -> list[str]:
    blocks: list[str] = []
    for match in re.finditer(header_pattern, text):
        idx = match.end()
        while idx < len(text) and text[idx].isspace():
            idx += 1
        if idx >= len(text) or text[idx] != "{":
            continue
        depth = 0
        start = idx + 1
        for pos in range(idx, len(text)):
            ch = text[pos]
            if ch == "{":
                depth += 1
            elif ch == "}":
                depth -= 1
                if depth == 0:
                    blocks.append(text[start:pos])
                    break
    return blocks


def check_whatsnew_menu_placement() -> None:
    menu_commands = (ROOT / "MDWriter/UIComponents/MenuCommands.swift").read_text(encoding="utf-8")
    app_file = (ROOT / "MDWriter/App/MDWriterApp.swift").read_text(encoding="utf-8")

    # Help menu must host showWhatsNew.
    help_blocks = extract_brace_blocks(menu_commands, r"CommandGroup\s*\(\s*replacing:\s*\.help\s*\)")
    if not any("showWhatsNew" in block for block in help_blocks):
        raise CheckFailure("WhatsNew menu entry must live inside CommandGroup(replacing: .help)")

    # About / appInfo group must NOT host WhatsNew.
    for path, text in [
        ("MDWriter/App/MDWriterApp.swift", app_file),
        ("MDWriter/UIComponents/MenuCommands.swift", menu_commands),
    ]:
        for body in extract_brace_blocks(text, r"CommandGroup\s*\(\s*after:\s*\.appInfo\s*\)"):
            if re.search(r"WhatsNew|showWhatsNew", body):
                raise CheckFailure(
                    f"WhatsNew entry forbidden in CommandGroup(after: .appInfo) ({path})"
                )


def check_image_manager_security() -> None:
    img_mgr = (ROOT / "MDWriter/Core/Services/ImageManager.swift").read_text(encoding="utf-8")
    for token in ['contains("..")', "resolvingSymlinksInPath()", "allowedPaths"]:
        if token not in img_mgr:
            raise CheckFailure(f"ImageManager.swift missing path traversal guard: {token}")


def check_design_tokens_and_export_decoupling() -> None:
    website = (ROOT / "website/index.html").read_text(encoding="utf-8")
    required_tokens = [
        "--paper: #F4EFE3;",
        "--card: #FBF7EC;",
        "--ink: #1F1B16;",
        "--accent: #2A4866;",
        "--accent-2: #B86E3D;",
        "Source Serif 4",
        "Noto Serif SC",
        "JetBrains Mono",
    ]
    for token in required_tokens:
        if token not in website:
            raise CheckFailure(f"website/index.html missing canonical design token: {token}")

    if "backdrop-filter" in website:
        raise CheckFailure("website/index.html violates editorial design system (backdrop-filter)")

    for radius_match in re.finditer(r"border-radius\s*:\s*(\d+)px", website):
        px = int(radius_match.group(1))
        if px >= 24 and px != 9999:
            raise CheckFailure(
                f"website/index.html uses oversized pill border-radius: {px}px (max editorial radius < 24px)"
            )

    export_style = (ROOT / "MDWriter/Features/Export/ExportStyle.swift").read_text(encoding="utf-8")
    if "MarkdownTheme" in export_style:
        raise CheckFailure("ExportStyle.swift must remain decoupled from MarkdownTheme")


def check_shell_script_safety() -> None:
    for sh_file in sorted((ROOT / "scripts").glob("*.sh")):
        text = sh_file.read_text(encoding="utf-8")
        if "set -euo pipefail" not in text:
            raise CheckFailure(f"{sh_file.relative_to(ROOT)} must include 'set -euo pipefail'")


def check_out_of_process_llm_boundary() -> None:
    project_text = (ROOT / "Project.swift").read_text(encoding="utf-8")

    # ChatClientKit remains forbidden project-wide.
    if re.search(r"ChatClientKit", project_text, flags=re.IGNORECASE):
        raise CheckFailure("Project.swift adds forbidden package 'ChatClientKit'")

    # Extract the main MDWriter app target block and ensure it NEVER links local MLX/LLM inference products.
    main_target_match = re.search(
        r'\.target\s*\(\s*name:\s*"MDWriter"\s*,.*?product:\s*\.app\b(.*?)(?=\.target\s*\(|\Z)',
        project_text,
        flags=re.DOTALL,
    )
    if not main_target_match:
        raise CheckFailure("Could not locate main MDWriter .app target in Project.swift")
    main_target_block = main_target_match.group(1)
    for forbidden_product in ["MLXLLM", "MLXLMCommon", "MLXHuggingFace", "mlx-swift"]:
        if re.search(re.escape(forbidden_product), main_target_block, flags=re.IGNORECASE):
            raise CheckFailure(
                f"Main MDWriter .app target links forbidden in-process LLM product '{forbidden_product}'; keep inference in XPC"
            )

    # If mlx-swift-lm is declared, verify it is strictly hosted inside an isolated .xpc target.
    if re.search(r"mlx-swift-lm", project_text, flags=re.IGNORECASE):
        xpc_match = re.search(
            r'\.target\s*\(\s*name:\s*"MDWriterInferenceService"\s*,.*?product:\s*\.xpc\b',
            project_text,
            flags=re.DOTALL,
        )
        if not xpc_match:
            raise CheckFailure(
                "mlx-swift-lm declared in Project.swift without isolated MDWriterInferenceService (.xpc) target"
            )


def check_export_style_renderer_parity() -> None:
    export_style = (ROOT / "MDWriter/Features/Export/ExportStyle.swift").read_text(encoding="utf-8")
    enum_match = re.search(r"enum\s+ExportStyle\b.*?\{(.*?)\n\}", export_style, flags=re.DOTALL)
    if not enum_match:
        raise CheckFailure("Could not locate enum ExportStyle in ExportStyle.swift")
    cases = re.findall(r"^\s*case\s+([A-Za-z_][A-Za-z0-9_]*)\b", enum_match.group(1), flags=re.MULTILINE)
    if not cases:
        raise CheckFailure("No cases found in ExportStyle")

    mrs = (ROOT / "MDWriter/Core/Services/MarkdownRenderService.swift").read_text(encoding="utf-8")
    p_start = mrs.find("func resolvePalette")
    p_end = mrs.find("func editorThemePalette")
    c_start = mrs.find("func buildDocumentCSS")
    if p_start == -1 or p_end == -1 or c_start == -1:
        raise CheckFailure("Could not locate resolvePalette/buildDocumentCSS in MarkdownRenderService.swift")
    palette_sec = mrs[p_start:p_end]
    css_sec = mrs[c_start:]

    for case_name in cases:
        if f".{case_name}" not in palette_sec:
            raise CheckFailure(f"ExportStyle.{case_name} missing from MarkdownRenderService.resolvePalette")
        if f".{case_name}" not in css_sec:
            raise CheckFailure(f"ExportStyle.{case_name} missing from MarkdownRenderService.buildDocumentCSS")


def check_sse_parser_decoder_reuse() -> None:
    sse_text = (ROOT / "MDWriter/Core/Services/LLM/SSEParser.swift").read_text(encoding="utf-8")
    # Ensure JSONDecoder() is not re-instantiated inside function bodies (use shared static/stored decoder).
    for func_match in re.finditer(r"func\s+[A-Za-z_][A-Za-z0-9_]*\s*\([^)]*\)[^{]*\{", sse_text):
        idx = func_match.end() - 1
        depth = 0
        body = ""
        for pos in range(idx, len(sse_text)):
            if sse_text[pos] == "{":
                depth += 1
            elif sse_text[pos] == "}":
                depth -= 1
                if depth == 0:
                    body = sse_text[idx:pos + 1]
                    break
        if "JSONDecoder()" in body:
            raise CheckFailure(
                "SSEParser.swift allocates JSONDecoder() inside a function body; reuse a shared static/instance decoder"
            )


def check_repo_hygiene() -> None:
    tracked = git_tracked_files()
    forbidden_logs = [
        f
        for f in tracked
        if f.endswith(".log")
        or re.match(r"^build_(output|log).*\.txt$", os.path.basename(f))
    ]
    if forbidden_logs:
        raise CheckFailure(f"Tracked temporary log files found: {', '.join(forbidden_logs)}")

    # Check tracked config/script/doc files for hardcoded /Users/<name>/ personal paths.
    home_path_re = re.compile("/" + "Users/[A-Za-z0-9._-]+/")
    for rel in tracked:
        if rel.startswith(("MDWriter/Assets.xcassets/", "images/", "website/assets/")):
            continue
        if not rel.endswith((".json", ".yml", ".yaml", ".sh", ".py", ".swift", ".md")):
            continue
        if rel in ("scripts/check_repo_invariants.py", ".swiftlint.yml"):
            continue
        p = ROOT / rel
        if not p.is_file():
            continue
        content = p.read_text(encoding="utf-8", errors="ignore")
        if home_path_re.search(content):
            raise CheckFailure(f"Hardcoded personal home path in tracked file: {rel}")


def main() -> int:
    checks = [
        ("tuist_project_spec", check_tuist_project_spec),
        ("release_workflow_guardrails", check_release_workflow_guardrails),
        ("version_and_changelog_sync", check_version_and_changelog_sync),
        ("localization_integrity", check_localization_integrity),
        ("swiftdata_model_boundary", check_swiftdata_model_boundary),
        ("whatsnew_menu_placement", check_whatsnew_menu_placement),
        ("image_manager_security", check_image_manager_security),
        ("design_tokens_and_export_decoupling", check_design_tokens_and_export_decoupling),
        ("out_of_process_llm_boundary", check_out_of_process_llm_boundary),
        ("export_style_renderer_parity", check_export_style_renderer_parity),
        ("sse_parser_decoder_reuse", check_sse_parser_decoder_reuse),
        ("shell_script_safety", check_shell_script_safety),
        ("repo_hygiene", check_repo_hygiene),
    ]

    failures: list[tuple[str, str]] = []
    for name, fn in checks:
        try:
            fn()
            print(f"[PASS] {name}")
        except CheckFailure as exc:
            print(f"[FAIL] {name}: {exc}", file=sys.stderr)
            failures.append((name, str(exc)))

    if failures:
        print(f"\n{len(failures)}/{len(checks)} invariant check(s) failed.", file=sys.stderr)
        return 1
    print(f"\nAll {len(checks)} repository invariant checks passed.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
