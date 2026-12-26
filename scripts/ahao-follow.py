#!/usr/bin/env python3
"""Compare the fork's two branches without checking out, merging, pushing or touching main."""
import argparse
import json
from pathlib import Path
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[1]
MAIN = "refs/remotes/origin/main"
CUSTOM = "refs/remotes/origin/ahao"


def git(*args):
    return subprocess.run(["git", *args], cwd=ROOT, check=True, capture_output=True,
                          text=True).stdout.rstrip("\n")


def changed(base, tip):
    return set(git("diff", "--no-renames", "--name-only", "-z", base, tip).split("\0")) - {""}


def status(fetch=False):
    if fetch:
        url = git("remote", "get-url", "origin").removesuffix(".git")
        if url not in ("https://github.com/ihao/tailremote", "git@github.com:ihao/tailremote",
                       "ssh://git@github.com/ihao/tailremote"):
            raise ValueError("origin must be ihao/tailremote")
        git("fetch", "--atomic", "--no-tags", "origin",
            "refs/heads/main:" + MAIN, "refs/heads/ahao:" + CUSTOM)
    main = git("rev-parse", "--verify", MAIN + "^{commit}")
    custom = git("rev-parse", "--verify", CUSTOM + "^{commit}")
    base = git("merge-base", main, custom)
    incoming = changed(base, main)
    touched = sorted(incoming & changed(base, custom))
    report = {
        "main": main, "ahao": custom, "base": base,
        "pending": int(git("rev-list", "--count", custom + ".." + main)),
        "custom": int(git("rev-list", "--count", main + ".." + custom)),
        "incoming": sorted(incoming), "overlap": touched, "conflicts": [],
        "state": "current",
    }
    if main != base:
        # merge-tree writes temporary objects only. No worktree changes or merge commit.
        result = subprocess.run(["git", "merge-tree", "--write-tree", "--name-only",
                                 "--no-messages", "-z", custom, main],
                                cwd=ROOT, capture_output=True, text=True)
        if result.returncode not in (0, 1):
            raise ValueError("git merge-tree failed, check Git version and repository state")
        if result.returncode:
            report["state"] = "conflicts"
            report["conflicts"] = [p for p in result.stdout.split("\0")[1:] if p]
        else:
            report["state"] = "review"
    return report


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--fetch", action="store_true", help="first fetch only main and ahao from the fork")
    args = parser.parse_args()
    try:
        report = status(args.fetch)
    except (ValueError, subprocess.CalledProcessError, OSError) as error:
        print(f"Branch check failed: {error}", file=sys.stderr)
        sys.exit(2)
    print(json.dumps(report, ensure_ascii=False, indent=2))
    sys.exit(1 if report["state"] == "conflicts" else 0)
