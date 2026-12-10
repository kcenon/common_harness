"""Unit tests for scripts/check-context-budget.py (#1132).

Run: python3 tests/scripts/test_context_budget.py
"""

import contextlib
import importlib.util
import io
from pathlib import Path
import sys
import tempfile
import unittest

REPO = Path(__file__).resolve().parents[2]
SCRIPT = REPO / "scripts" / "check-context-budget.py"
spec = importlib.util.spec_from_file_location("check_context_budget", SCRIPT)
mod = importlib.util.module_from_spec(spec)
sys.modules[spec.name] = mod
spec.loader.exec_module(mod)


def run(*args: str) -> tuple[int, str, str]:
    out = io.StringIO()
    err = io.StringIO()
    with contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
        code = mod.main(list(args))
    return code, out.getvalue(), err.getvalue()


class ContextBudgetTests(unittest.TestCase):
    def test_repo_is_within_default_budget(self):
        code, out, err = run("--root", str(REPO))
        self.assertEqual(code, 0, err)
        self.assertIn("check-context-budget:", out)

    def test_exceeding_budget_fails(self):
        code, _out, err = run("--root", str(REPO), "--max-bytes", "100")
        self.assertEqual(code, 1)
        self.assertIn("exceeds budget", err)

    def test_only_always_apply_rules_are_counted(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            for rel in mod.ALWAYS_LOADED_FILES:
                p = root / rel
                p.parent.mkdir(parents=True, exist_ok=True)
                p.write_text("x\n", encoding="utf-8")
            always = root / "adapters/claude/rules/core/always.md"
            always.parent.mkdir(parents=True, exist_ok=True)
            always.write_text("---\nalwaysApply: true\n---\nbody\n", encoding="utf-8")
            deferred = root / "adapters/claude/rules/core/deferred.md"
            deferred.write_text("---\nalwaysApply: false\npaths: ['a/**']\n---\nbody\n", encoding="utf-8")

            entries = dict(mod.collect_always_loaded(root))
            self.assertIn("adapters/claude/rules/core/always.md", entries)
            self.assertNotIn("adapters/claude/rules/core/deferred.md", entries)


if __name__ == "__main__":
    unittest.main(verbosity=2)
