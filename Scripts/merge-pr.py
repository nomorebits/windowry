#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later
"""Run from a trusted checkout of main. Default to a read-only check."""
import argparse
import json
from pathlib import Path
import runpy
import subprocess

REPO = "nomorebits/windowry"
REQUIRED = {("PR title", "Conventional PR title"), ("CI", "Build, test and release gates")}
valid = runpy.run_path(str(Path(__file__).with_name("check-policy.py")))["valid"]


def check_results(results):
    for workflow, name in REQUIRED:
        matches = [row for row in results if row["workflow"] == workflow and row["name"] == name
                   and row["event"] == "pull_request"]
        if len(matches) != 1 or matches[0]["state"] != "SUCCESS":
            raise SystemExit(f"Missing or unsuccessful check: {name}")


def merge(number, apply=False):
    def read(*args):
        return json.loads(subprocess.check_output(["gh", "pr", args[0], str(number), "-R", REPO, *args[1:]]))

    def snapshot():
        return read("view", "--json", "state,isDraft,baseRefName,baseRefOid,headRefOid,title,mergeable,reviewDecision")

    pr = snapshot()
    if (pr["state"] != "OPEN" or pr["isDraft"] or pr["baseRefName"] != "main"
            or pr["mergeable"] != "MERGEABLE" or pr["reviewDecision"] in {"CHANGES_REQUESTED", "REVIEW_REQUIRED"}):
        raise SystemExit("Expected a mergeable, non-draft PR into main with no outstanding review requirement.")
    if not valid("title", pr["title"]):
        raise SystemExit("Fix the PR title before merging.")
    check_results(read("checks", "--json", "name,workflow,event,state"))
    comparison = f'{pr["baseRefOid"]}...{pr["headRefOid"]}'
    behind = subprocess.check_output(["gh", "api", f"repos/{REPO}/compare/{comparison}", "--jq", ".behind_by"])
    if behind.strip() != b"0" or snapshot() != pr:
        raise SystemExit("The PR changed or is behind main. Update the branch and check again.")
    if apply:
        subprocess.run(["gh", "pr", "merge", str(number), "-R", REPO, "--squash",
                        "--match-head-commit", pr["headRefOid"], "--subject", f'{pr["title"]} (#{number})',
                        "--body", ""], check=True)
    else:
        print(f"PR #{number} passed. Run again with --merge to squash it.")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("number", type=int)
    parser.add_argument("--merge", action="store_true", help="Squash merge after checking")
    args = parser.parse_args()
    if args.number < 1:
        parser.error("A positive PR number is required.")
    merge(args.number, args.merge)
