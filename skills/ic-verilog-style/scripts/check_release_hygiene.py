#!/usr/bin/env python3
"""Local Release Hygiene & Provenance Scanner for OpenXIP-Skills.

Checks repository files before any future packaging/release:
  1. No hardcoded host absolute paths (Windows drive paths / personal home dirs)
  2. No secret/token patterns (PEM keys, API tokens, embedded credentials)
  3. No raw vendor report files (.rpt/.dcp/.xci) or vendor copyright banners
  4. All rtl/common/*.v files carry SPDX-License-Identifier headers
  5. All skills/*/SKILL.md files have valid YAML frontmatter

Exit codes:
  0 : PASS (0 findings)
  1 : FAIL (findings reported)
"""

import argparse
import os
import re
import sys

SKIP_DIRS = {".git", "__pycache__", "build", ".Xil"}
FORBIDDEN_EXTS = {".rpt", ".dcp", ".bit", ".wlf", ".vcd", ".fst"}

SECRET_RE = re.compile(
    r"(-----BEGIN [A-Z ]*PRIVATE KEY-----|ghp_[A-Za-z0-9]{20,}|github_pat_[A-Za-z0-9_]{20,}|AKIA[0-9A-Z]{16}|sk-[A-Za-z0-9]{20,})"
)
ABS_PATH_RE = re.compile(
    r"([A-Za-z]:\\(Users|Xilinx|Modelsim|intelFPGA)|/home/[A-Za-z0-9_.-]+/|/mnt/[a-z]/)"
)
IP_ADDR_RE = re.compile(r"\b(?:\d{1,3}\.){3}\d{1,3}\b")
VENDOR_RPT_RE = re.compile(
    r"(Copyright\s+1986-\d{4}\s+Xilinx,\s+Inc\.\s+All\s+Rights\s+Reserved|Mentor Graphics Corporation)"
)


def scan_repo(root: str, allow_example_paths: bool) -> list:
    findings = []
    for dirpath, dirnames, filenames in os.walk(root):
        dirnames[:] = [d for d in dirnames if d not in SKIP_DIRS]
        for fname in filenames:
            full = os.path.join(dirpath, fname)
            rel = os.path.relpath(full, root).replace("\\", "/")
            ext = os.path.splitext(fname)[1].lower()

            if ext in FORBIDDEN_EXTS:
                findings.append(f"[FORBIDDEN_ARTIFACT] {rel}")
                continue

            if ext not in {".v", ".md", ".py", ".json", ".tcl", ".sh", ".txt", ""}:
                continue

            try:
                text = open(full, "r", encoding="utf-8", errors="ignore").read()
            except OSError as exc:
                findings.append(f"[READ_ERROR] {rel}: {exc}")
                continue

            if rel.startswith("rtl/common/") and ext == ".v":
                if "SPDX-License-Identifier:" not in text[:500]:
                    findings.append(f"[MISSING_SPDX] {rel}")

            if rel.startswith("skills/") and fname == "SKILL.md":
                if not text.startswith("---\nname:"):
                    findings.append(f"[BAD_FRONTMATTER] {rel}")

            # Skip self-regex definitions when scanning this script itself
            if rel.endswith("check_release_hygiene.py"):
                continue

            if SECRET_RE.search(text):
                findings.append(f"[SECRET_PATTERN] {rel}")

            if IP_ADDR_RE.search(text):
                findings.append(f"[IP_ADDRESS] {rel}")

            if VENDOR_RPT_RE.search(text):
                findings.append(f"[VENDOR_REPORT_BANNER] {rel}")

            if not allow_example_paths and ABS_PATH_RE.search(text):
                findings.append(f"[ABS_HOST_PATH] {rel}")

    return findings


def main() -> int:
    ap = argparse.ArgumentParser(description="OpenXIP release hygiene & provenance check")
    ap.add_argument("--root", default=".", help="Repository root directory")
    ap.add_argument("--allow-example-paths", action="store_true",
                    help="Allow example Windows/Linux paths in docs/scripts")
    args = ap.parse_args()

    findings = scan_repo(os.path.abspath(args.root), args.allow_example_paths)
    if findings:
        print(f"[HYGIENE FAIL] {len(findings)} issue(s) found:")
        for item in findings:
            print(" ", item)
        return 1
    print("[HYGIENE PASS] 0 secrets, 0 vendor reports, 0 missing SPDX, 0 invalid frontmatter.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
