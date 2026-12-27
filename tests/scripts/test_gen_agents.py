"""Behavior tests for tools/gen_agents.py (#1081).

Each case names the defect it catches. The TOML cases need tomllib (Python
3.11+, which CI's setup-python provides) or tomli; without either they are
skipped, and the skip is printed, unless GEN_AGENTS_REQUIRE_TOML is set.
Run: python3 tests/scripts/test_gen_agents.py
"""

import contextlib
import importlib.util
import io
import os
from pathlib import Path
import shutil
import sys
import tempfile
import unittest

try:
    import tomllib
except ImportError:  # Python < 3.11
    try:
        import tomli as tomllib
    except ImportError:
        tomllib = None

REPO = Path(__file__).resolve().parents[2]
SCRIPT = REPO / "tools" / "gen_agents.py"
spec = importlib.util.spec_from_file_location("gen_agents", SCRIPT)
gen = importlib.util.module_from_spec(spec)
sys.modules[spec.name] = gen
spec.loader.exec_module(gen)

TREES = (
    gen.ROLE_DIR,
    gen.CLAUDE_SETTINGS_DIR,
    gen.CLAUDE_OUT_DIR,
    gen.CODEX_OUT_DIR,
    gen.GEMINI_OUT_DIR,
    gen.ANTIGRAVITY_OUT_DIR,
)
# CI sets GEN_AGENTS_REQUIRE_TOML so that a missing parser fails, not skips.
needs_toml = unittest.skipIf(tomllib is None and not os.environ.get("GEN_AGENTS_REQUIRE_TOML"),
                             "tomllib/tomli not available")


def run(root, *args):
    """Run the generator against root; return (exit code, stderr)."""
    err = io.StringIO()
    with contextlib.redirect_stdout(io.StringIO()), contextlib.redirect_stderr(err):
        code = gen.main(["--root", str(root), *args])
    return code, err.getvalue()


def roles():
    return {p.stem: gen.read_role(p, REPO) for p in sorted((REPO / gen.ROLE_DIR).glob("*.md"))}


class Sandbox(unittest.TestCase):
    """A copy of the role sources and generated files to mutate."""

    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name)
        for tree in TREES:
            shutil.copytree(REPO / tree, self.root / tree)

    def edit(self, rel, old, new):
        path = self.root / rel
        text = path.read_text(encoding="utf-8")
        self.assertIn(old, text, f"fixture text not found in {rel}")
        path.write_text(text.replace(old, new, 1), encoding="utf-8")


class CommittedOutputTests(unittest.TestCase):
    def test_committed_files_equal_generator_output(self):
        # Defect: a role changed without regenerating, or a generated file
        # changed by hand, in the repository itself.
        code, err = run(REPO, "--check")
        self.assertEqual(code, 0, err)

    def test_every_role_has_all_outputs(self):
        # Defect: a role that one tool silently does not get.
        names = set(roles())
        self.assertEqual(len(names), 9)
        for name in names:
            self.assertTrue((REPO / gen.CLAUDE_OUT_DIR / f"{name}.md").is_file(), name)
            self.assertTrue((REPO / gen.CODEX_OUT_DIR / f"{name}.toml").is_file(), name)
            self.assertTrue((REPO / gen.GEMINI_OUT_DIR / f"{name}.md").is_file(), name)
            self.assertTrue((REPO / gen.ANTIGRAVITY_OUT_DIR / name / "agent.md").is_file(), name)


class CheckModeTests(Sandbox):
    def test_unchanged_copy_passes(self):
        # Control for the cases below: the copy itself is in sync.
        self.assertEqual(run(self.root, "--check")[0], 0)

    def test_hand_edit_of_claude_file_fails(self):
        # Defect: --check compares only one tool's output.
        self.edit(f"{gen.CLAUDE_OUT_DIR}/qa-reviewer.md", "maxTurns: 30", "maxTurns: 99")
        code, err = run(self.root, "--check")
        self.assertEqual(code, 2)
        self.assertIn("qa-reviewer.md: differs", err)

    def test_hand_edit_of_codex_file_fails(self):
        self.edit(f"{gen.CODEX_OUT_DIR}/analyst.toml", "# Analyst Agent", "# Analyst")
        code, err = run(self.root, "--check")
        self.assertEqual(code, 2)
        self.assertIn("analyst.toml: differs", err)

    def test_hand_edit_of_gemini_file_fails(self):
        self.edit(f"{gen.GEMINI_OUT_DIR}/analyst.md", "kind: local", "kind: remote")
        code, err = run(self.root, "--check")
        self.assertEqual(code, 2)
        self.assertIn("analyst.md: differs", err)

    def test_hand_edit_of_antigravity_file_fails(self):
        self.edit(f"{gen.ANTIGRAVITY_OUT_DIR}/analyst/agent.md", "subagent: true", "subagent: false")
        code, err = run(self.root, "--check")
        self.assertEqual(code, 2)
        self.assertIn("analyst/agent.md: differs", err)

    def test_generated_file_without_role_fails(self):
        # Defect: a removed role leaves an agent file that is still installed.
        shutil.copy(self.root / gen.CODEX_OUT_DIR / "analyst.toml",
                    self.root / gen.CODEX_OUT_DIR / "retired.toml")
        code, err = run(self.root, "--check")
        self.assertEqual(code, 2)
        self.assertIn("retired.toml: no role", err)

    def test_stale_antigravity_file_fails_and_is_removed(self):
        stale_dir = self.root / gen.ANTIGRAVITY_OUT_DIR / "retired"
        stale_dir.mkdir(parents=True, exist_ok=True)
        shutil.copy(self.root / gen.ANTIGRAVITY_OUT_DIR / "analyst" / "agent.md",
                    stale_dir / "agent.md")
        code, err = run(self.root, "--check")
        self.assertEqual(code, 2)
        self.assertIn("retired/agent.md: no role", err)
        self.assertEqual(run(self.root)[0], 0)
        self.assertFalse(stale_dir.exists())

    def test_write_mode_repairs_a_hand_edit(self):
        self.edit(f"{gen.CLAUDE_OUT_DIR}/analyst.md", "model: opus", "model: haiku")
        self.assertEqual(run(self.root)[0], 0)
        self.assertEqual(run(self.root, "--check")[0], 0)


class SourceRuleTests(Sandbox):
    def test_tool_setting_in_role_file_is_rejected(self):
        # Defect: a tool setting creeps into the tool-neutral role.
        self.edit(f"{gen.ROLE_DIR}/analyst.md", "writes: true", "writes: true\nmodel: opus")
        code, err = run(self.root, "--check")
        self.assertEqual(code, 1)
        self.assertIn("model: opus", err)

    def test_read_only_role_with_write_tool_is_rejected(self):
        # Defect: the role says read-only while Claude Code grants Write.
        self.edit(f"{gen.CLAUDE_SETTINGS_DIR}/qa-reviewer.yaml",
                  "tools: Read, Grep, Glob, Bash", "tools: Read, Grep, Glob, Bash, Write")
        code, err = run(self.root, "--check")
        self.assertEqual(code, 1)
        self.assertIn("writes: false", err)

    def test_writing_role_without_write_tool_is_rejected(self):
        self.edit(f"{gen.CLAUDE_SETTINGS_DIR}/documentation-writer.yaml",
                  "tools: Read, Write, Edit, Glob", "tools: Read, Glob")
        self.assertEqual(run(self.root, "--check")[0], 1)


class ClaudeOutputTests(unittest.TestCase):
    def test_frontmatter_starts_with_marker_then_name_and_description(self):
        # Defect: the note moves to line 1, where Claude Code needs '---',
        # or turns into a key a loader would read.
        for name, role in roles().items():
            lines = (REPO / gen.CLAUDE_OUT_DIR / f"{name}.md").read_text(encoding="utf-8").split("\n")
            self.assertEqual(lines[0], "---", name)
            self.assertTrue(lines[1].startswith("# " + gen.GENERATED_MARK), name)
            self.assertEqual(lines[2], f"name: {name}")
            self.assertEqual(lines[3], f"description: {role['description']}")


@needs_toml
class CodexOutputTests(unittest.TestCase):
    def load(self, name):
        return tomllib.loads((REPO / gen.CODEX_OUT_DIR / f"{name}.toml").read_text(encoding="utf-8"))

    def test_toml_parses_with_exactly_the_three_keys(self):
        # Defect: an extra key, which makes Codex drop the whole role.
        for name, role in roles().items():
            data = self.load(name)
            self.assertEqual(set(data), {"name", "description", "developer_instructions"}, name)
            self.assertEqual(data["name"], name)
            self.assertEqual(data["description"], role["description"])
            # Defect: quoting changes the instructions on the way to TOML.
            self.assertTrue(data["developer_instructions"].endswith(role["body"].lstrip("\n")), name)

    def test_read_only_note_is_first_line_of_read_only_roles_only(self):
        # Defect: a read-only role loses the note, or a writing role gets it.
        seen = set()
        for name, role in roles().items():
            text = self.load(name)["developer_instructions"]
            first = text.split("\n", 1)[0]
            if role["writes"]:
                self.assertNotIn(gen.CODEX_READ_ONLY_NOTE, text, name)
            else:
                self.assertEqual(first, gen.CODEX_READ_ONLY_NOTE, name)
            seen.add(role["writes"])
        self.assertEqual(seen, {True, False})

    def test_instructions_that_need_escaping_round_trip(self):
        # Defect: text with ''' or backslashes breaks the TOML or changes.
        body = "Use '''raw''' and \"quotes\" and C:\\path\\n here.\nEnds with '"
        rendered = gen.render_codex({"name": "x", "description": 'say "hi"', "writes": True,
                                     "body": body})
        data = tomllib.loads(rendered)
        self.assertEqual(data["developer_instructions"], body)
        self.assertEqual(data["description"], 'say "hi"')


class GeminiOutputTests(unittest.TestCase):
    ALLOWED_KEYS = {"name", "description", "kind", "tools"}

    def test_frontmatter_uses_only_strict_schema_keys(self):
        # Defect: an unknown top-level key causes Gemini CLI's strict loader to
        # reject the agent definition (G5).
        seen = set()
        for name, role in roles().items():
            text = (REPO / gen.GEMINI_OUT_DIR / f"{name}.md").read_text(encoding="utf-8")
            front, body = gen.split_frontmatter(text, name)
            self.assertTrue(front[0].startswith("# " + gen.GENERATED_MARK), name)
            keys = set()
            tools = []
            in_tools = False
            for line in front[1:]:
                if line.startswith("  - ") and in_tools:
                    tools.append(line[4:])
                    continue
                in_tools = False
                key, sep, value = line.partition(":")
                self.assertTrue(sep, f"{name}: malformed frontmatter line {line!r}")
                self.assertIn(key, self.ALLOWED_KEYS, f"{name}: disallowed key {key!r}")
                keys.add(key)
                if key == "tools":
                    in_tools = True
            if role["writes"]:
                self.assertEqual(keys, {"name", "description", "kind"}, name)
                self.assertEqual(tools, [], name)
            else:
                self.assertEqual(keys, {"name", "description", "kind", "tools"}, name)
                self.assertEqual(tuple(tools), gen.GEMINI_READ_ONLY_TOOLS, name)
            self.assertEqual(body, role["body"], name)
            seen.add(role["writes"])
        self.assertEqual(seen, {True, False})


class AntigravityOutputTests(unittest.TestCase):
    ALLOWED_KEYS = {
        "name",
        "description",
        "mainAgent",
        "subagent",
        "commandExecutionPolicy",
        "tools",
    }

    def test_frontmatter_and_tools_match_role(self):
        seen = set()
        for name, role in roles().items():
            text = (REPO / gen.ANTIGRAVITY_OUT_DIR / name / "agent.md").read_text(encoding="utf-8")
            front, body = gen.split_frontmatter(text, name)
            self.assertTrue(front[0].startswith("# " + gen.GENERATED_MARK), name)
            parsed = {}
            tools = []
            in_tools = False
            for line in front[1:]:
                if line.startswith("  - ") and in_tools:
                    tools.append(line[4:])
                    continue
                in_tools = False
                key, sep, value = line.partition(":")
                self.assertTrue(sep, f"{name}: malformed frontmatter line {line!r}")
                self.assertIn(key, self.ALLOWED_KEYS, f"{name}: disallowed key {key!r}")
                parsed[key] = value.strip()
                if key == "tools":
                    in_tools = True
            self.assertEqual(parsed.get("mainAgent"), "false", name)
            self.assertEqual(parsed.get("subagent"), "true", name)
            if role["writes"]:
                self.assertEqual(
                    set(parsed),
                    {"name", "description", "mainAgent", "subagent", "tools"},
                    name,
                )
                self.assertEqual(tuple(tools), gen.ANTIGRAVITY_WRITE_TOOLS, name)
            else:
                self.assertEqual(
                    set(parsed),
                    {"name", "description", "mainAgent", "subagent", "commandExecutionPolicy", "tools"},
                    name,
                )
                self.assertEqual(parsed.get("commandExecutionPolicy"), "off", name)
                self.assertEqual(tuple(tools), gen.ANTIGRAVITY_READ_ONLY_TOOLS, name)
            self.assertEqual(body, role["body"], name)
            seen.add(role["writes"])
        self.assertEqual(seen, {True, False})


if __name__ == "__main__":
    unittest.main(verbosity=2)
