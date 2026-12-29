# SPDX-License-Identifier: GPL-3.0-or-later
import json
import runpy
import unittest
from unittest.mock import patch
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
valid = runpy.run_path(str(ROOT / "Scripts/check-policy.py"))["valid"]


helper = runpy.run_path(str(ROOT / "Scripts/merge-pr.py"))


class PolicyTests(unittest.TestCase):
    def test_titles(self):
        for title in ("feat: add tab groups", "fix(settings): refresh permissions",
                      "refactor(cli)!: change JSON output", "ci: pin actions", "docs: clarify installation (#42)"):
            self.assertTrue(valid("title", title), title)

    def test_invalid_titles(self):
        for title in ("Update", "Fix: case", "fix(): empty", "fix:  text", "feat: ",
                      "feat:no space", "unknown: change", "fix: one\ntwo", "ci: text\r"):
            self.assertFalse(valid("title", title), title)

    def test_versions_and_tags(self):
        for version in ("0.0.0", "1.0.0", "10.20.30", "1.2.3-rc.1", "2.0.0-alpha-1.0", "1.0.0-01a"):
            self.assertTrue(valid("version", version))
            self.assertTrue(valid("tag", "v" + version))
            self.assertFalse(valid("tag", version))
            self.assertFalse(valid("version", "v" + version))

    def test_invalid_versions(self):
        for version in ("1.0", "1.01.2", "01.2.3", "1.2.3-01", "1.2.3-rc..1", "1.0.0-",
                        "1.0.0+meta", "1.0.0\n", "1.2.3.4", "1.2.3-rc.01", "1.2.3-rc_1"):
            self.assertFalse(valid("version", version), version)
            self.assertFalse(valid("tag", "v" + version), version)

    def test_required_checks_match_workflows(self):
        rules = json.loads((ROOT / ".github/main-ruleset.json").read_text())["rules"]
        required = next(r for r in rules if r["type"] == "required_status_checks")
        contexts = {c["context"] for c in required["parameters"]["required_status_checks"]}
        self.assertEqual(contexts, {"Conventional PR title", "Build, test and release gates"})
        workflows = (ROOT / ".github/workflows").glob("*.yml")
        job_names = {line.strip()[6:] for path in workflows for line in path.read_text().splitlines()
                     if line.startswith("    name: ")}
        self.assertTrue(contexts <= job_names)
        self.assertEqual(contexts, {name for _, name in helper["REQUIRED"]})


class MergeTests(unittest.TestCase):
    def setUp(self):
        self.pr = dict(state="OPEN", isDraft=False, baseRefName="main", baseRefOid="a" * 40,
                       headRefOid="b" * 40, title="fix: refresh permissions", mergeable="MERGEABLE",
                       reviewDecision=None)
        self.checks = [dict(workflow=w, name=n, event="pull_request", state="SUCCESS")
                       for w, n in helper["REQUIRED"]]

    def test_rejects_missing_pending_failed_or_wrong_event(self):
        for rows in ([], self.checks[:1], self.checks * 2,
                     [dict(c, event="push") for c in self.checks],
                     *([dict(c, state=s) for c in self.checks] for s in ["PENDING", "FAILURE", "SKIPPED"])):
            with self.assertRaises(SystemExit):
                helper["check_results"](rows)

    def test_merge_guards(self):
        start = [json.dumps(self.pr), json.dumps(self.checks)]
        for values in ([json.dumps(dict(self.pr, title="bad"))], [json.dumps(dict(self.pr, isDraft=True))],
                       start + [b"1"], start + [b"0", json.dumps(dict(self.pr, headRefOid="c" * 40))]):
            with patch("subprocess.check_output", side_effect=values), patch("subprocess.run") as run:
                with self.assertRaises(SystemExit):
                    helper["merge"](12, True)
                run.assert_not_called()

    def test_dry_run_and_pinned_merge(self):
        for apply in [False, True]:
            result = [json.dumps(self.pr), json.dumps(self.checks), b"0", json.dumps(self.pr)]
            with patch("subprocess.check_output", side_effect=result), patch("subprocess.run") as run:
                with patch("builtins.print"):
                    helper["merge"](12, apply)
                if not apply:
                    run.assert_not_called()
                    continue
                args = run.call_args[0][0]
                self.assertIn("--squash", args)
                self.assertEqual(args[args.index("--match-head-commit") + 1], self.pr["headRefOid"])


if __name__ == "__main__":
    unittest.main()
