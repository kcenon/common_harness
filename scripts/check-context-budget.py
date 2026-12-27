#!/usr/bin/env python3
"""Enforce an always-loaded context budget for global and project instructions.

Measures the files loaded on every session (global instructions, project
instructions, and any Claude Code rule with `alwaysApply: true`) and fails
when the combined size exceeds the configured byte ceiling (~4 bytes/token).

Usage:
  python3 scripts/check-context-budget.py [--root DIR] [--max-bytes N]

Exit codes:
  0  within budget
  1  over budget or missing required file
"""

from __future__ import annotations

import argparse
from pathlib import Path
import re
import sys

DEFAULT_MAX_BYTES = 24576  # ~6,144 tokens at ~4 bytes/token

ALWAYS_LOADED_FILES = (
    "global/CLAUDE.md",
    "global/commit-settings.md",
    "global/conversation-language.md.tmpl",
    "core/instructions/global.md",
    "project/CLAUDE.md",
    "core/instructions/project.md",
)

ALWAYS_APPLY_RE = re.compile(r"^alwaysApply:\s*true\s*$", re.MULTILINE)


def collect_always_loaded(root: Path) -> list[tuple[str, int]]:
    entries: list[tuple[str, int]] = []
    for rel in ALWAYS_LOADED_FILES:
        path = root / rel
        if not path.is_file():
            raise FileNotFoundError(f"required always-loaded file missing: {rel}")
        entries.append((rel, path.stat().st_size))

    rules_root = root / "adapters" / "claude" / "rules"
    if rules_root.is_dir():
        for path in sorted(rules_root.rglob("*.md")):
            text = path.read_text(encoding="utf-8")
            if text.startswith("---\n"):
                end = text.find("\n---", 4)
                frontmatter = text[4:end] if end != -1 else ""
                if ALWAYS_APPLY_RE.search(frontmatter):
                    rel = path.relative_to(root).as_posix()
                    entries.append((rel, path.stat().st_size))
    return entries


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument(
        "--root",
        type=Path,
        default=Path(__file__).resolve().parent.parent,
        help="repository root",
    )
    parser.add_argument(
        "--max-bytes",
        type=int,
        default=DEFAULT_MAX_BYTES,
        help=f"maximum always-loaded bytes (default: {DEFAULT_MAX_BYTES})",
    )
    args = parser.parse_args(argv)
    root = args.root.resolve()

    try:
        entries = collect_always_loaded(root)
    except FileNotFoundError as exc:
        print(f"check-context-budget: {exc}", file=sys.stderr)
        return 1

    total_bytes = sum(size for _, size in entries)
    est_tokens = total_bytes // 4
    max_tokens = args.max_bytes // 4
    for rel, size in entries:
        print(f"  {rel:50s} {size:6d} B (~{size // 4:4d} tok)")
    print(
        f"check-context-budget: {total_bytes} / {args.max_bytes} B "
        f"(~{est_tokens} / ~{max_tokens} tokens)"
    )
    if total_bytes > args.max_bytes:
        print(
            f"FAIL: always-loaded context exceeds budget by "
            f"{total_bytes - args.max_bytes} B",
            file=sys.stderr,
        )
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
