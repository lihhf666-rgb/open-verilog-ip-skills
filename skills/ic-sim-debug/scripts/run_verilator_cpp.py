#!/usr/bin/env python3
"""
Cross-Platform Verilator C++ Build & Run Runner with Strict Gate Enforcement,
Parameter Overrides (--params), Coverage Thresholds (--coverage / --min-line-cov /
--min-branch-cov), and Unified result.json Output.

Exit codes:
  0 : Build, simulation, log error scan, and coverage gates all passed
  2 : Missing RTL/TB input file or Verilator build failure
  3 : Simulation binary exited non-zero
  4 : Simulation stdout/stderr reported functional errors (e.g. Errors=N, FAIL, MISMATCH)
  5 : --coverage requested but coverage.dat missing or empty
  6 : Coverage below --min-line-cov / --min-branch-cov threshold
"""
from __future__ import annotations

import argparse
import json
import os
import re
import shlex
import subprocess
import sys
from pathlib import Path


def to_posix_path(p: Path, use_wsl: bool) -> str:
    r = p.resolve()
    if not use_wsl:
        return r.as_posix()
    drive = r.drive.rstrip(":").lower()
    rest = r.as_posix().split(":", 1)[1]
    return f"/mnt/{drive}{rest}"


def parse_coverage(cov_dat: Path) -> dict[str, dict[str, float | int]]:
    """Parse Verilator coverage.dat into structured per-category hit/total/pct."""
    if not cov_dat.exists():
        return {}
    totals: dict[str, list[int]] = {}
    for line in cov_dat.read_text(encoding="utf-8", errors="replace").splitlines():
        if not line.startswith("C "):
            continue
        m_type = re.search(r"\x01(?:t|page)\x02([^/\x01']+)", line)
        m_cnt = re.search(r"'\s+(\d+)\s*$", line)
        if not m_cnt:
            continue
        ctype = m_type.group(1) if m_type else "other"
        cnt = int(m_cnt.group(1))
        bucket = totals.setdefault(ctype, [0, 0])
        bucket[1] += 1
        if cnt > 0:
            bucket[0] += 1
    out: dict[str, dict[str, float | int]] = {}
    for k in sorted(totals.keys()):
        hit, tot = totals[k]
        pct = round((100.0 * hit / tot), 2) if tot > 0 else 100.0
        out[k] = {"hit": hit, "total": tot, "pct": pct}
    return out


def detect_log_errors(text: str) -> list[str]:
    """Detect functional failure indicators in simulation output even if TB exited 0."""
    findings: list[str] = []
    # Match nonzero Errors=N / Errors: N / ChkErr=N / Fail=N
    err_num_re = re.compile(r"\b(?:Errors|Err|ChkErr|Failures|Failed)\s*[:=]\s*([1-9]\d*)\b", re.IGNORECASE)
    # Match explicit failure tags (excluding compiler flags like -Wno-error or '0 errors')
    hard_fail_re = re.compile(
        r"(?:\[(?:FAIL|ERROR|TB_ERR|AXIS_CHK ERROR|AXI_CHK ERROR)\]|"
        r"\b(?:TEST\s+FAIL(?:ED)?|ASSERTION\s+FAILED|MISMATCH|FATAL\s+ERROR)\b)",
        re.IGNORECASE,
    )
    for ln in text.splitlines():
        s = ln.strip()
        if not s:
            continue
        # Ignore make / g++ / verilator compile lines
        if s.startswith(("g++", "ar ", "ranlib ", "make:", "/usr/bin/perl")):
            continue
        if err_num_re.search(s) or hard_fail_re.search(s):
            findings.append(s)
    return findings


def main() -> None:
    ap = argparse.ArgumentParser(description="Compile, run, and strictly gate a Verilator C++ testbench.")
    ap.add_argument("--top", required=True, help="Top Verilog module name")
    ap.add_argument("--rtl", nargs="+", required=True, help="Verilog .v source files")
    ap.add_argument("--tb", required=True, help="C++ testbench .cpp file")
    ap.add_argument("--build-dir", default="build/obj_verilator", help="Build output directory")
    ap.add_argument("--params", nargs="*", default=[], help="Optional parameter overrides KEY=VAL")
    ap.add_argument("--coverage", action="store_true", help="Enable Verilator line/branch coverage gate")
    ap.add_argument("--coverage-toggle", action="store_true", help="Also enable bit-level toggle coverage")
    ap.add_argument("--min-line-cov", type=float, default=0.0, help="Minimum required v_line coverage percent (0..100)")
    ap.add_argument("--min-branch-cov", type=float, default=0.0, help="Minimum required v_branch coverage percent (0..100)")
    ap.add_argument("--result-json", default="", help="Optional path for unified result.json (default: <build-dir>/result.json)")
    ap.add_argument("--exe-args", nargs="*", default=[], help="Optional CLI args passed to simulation binary")
    ap.add_argument("--wsl-distro", default=os.environ.get("WSL_DISTRO", ""), help="Optional WSL distro name on Windows")
    args = ap.parse_args()

    use_wsl = (os.name == "nt")
    bdir = Path(args.build_dir).resolve()
    bdir.mkdir(parents=True, exist_ok=True)
    res_path = Path(args.result_json).resolve() if args.result_json else (bdir / "result.json")

    result: dict = {
        "tool": "run_verilator_cpp",
        "top": args.top,
        "params": args.params,
        "status": "FAIL",
        "exit_code": 1,
        "sim_returncode": None,
        "detected_log_errors": [],
        "coverage": {},
        "gate_errors": [],
    }

    def finish(code: int) -> None:
        result["exit_code"] = code
        result["status"] = "PASS" if code == 0 else "FAIL"
        res_path.parent.mkdir(parents=True, exist_ok=True)
        res_path.write_text(json.dumps(result, indent=2) + "\n", encoding="utf-8")
        sys.exit(code)

    rtl_paths = []
    for f in args.rtl:
        p = Path(f)
        if not p.exists():
            msg = f"RTL file not found: {p.resolve()}"
            print(f"[SIM FAIL] {msg}", file=sys.stderr)
            result["gate_errors"].append(msg)
            finish(2)
        rtl_paths.append(to_posix_path(p, use_wsl))

    tb_p = Path(args.tb)
    if not tb_p.exists():
        msg = f"TB file not found: {tb_p.resolve()}"
        print(f"[SIM FAIL] {msg}", file=sys.stderr)
        result["gate_errors"].append(msg)
        finish(2)
    tb_posix = to_posix_path(tb_p, use_wsl)
    bdir_posix = to_posix_path(bdir, use_wsl)

    rtl_q = " ".join(shlex.quote(x) for x in rtl_paths)
    top_q = shlex.quote(args.top)
    tb_q = shlex.quote(tb_posix)
    bdir_q = shlex.quote(bdir_posix)
    exe_args_q = " ".join(shlex.quote(x) for x in args.exe_args)
    v_params = " ".join(f"-G{shlex.quote(kv)}" for kv in args.params)

    cov_flags = ""
    if args.coverage and args.coverage_toggle:
        cov_flags = "--coverage-line --coverage-toggle"
    elif args.coverage:
        cov_flags = "--coverage-line"
    elif args.coverage_toggle:
        cov_flags = "--coverage-toggle"
    use_cov = bool(cov_flags)
    opt_lvl = "-O1" if use_cov else "-O3"
    split_flags = "--output-split 2000 --output-split-cfuncs 500 -MAKEFLAGS OPT_FAST=-O0" if use_cov else ""
    cflags = "-O0 -std=c++17 -DVM_COVERAGE_ENABLED" if use_cov else "-O3 -std=c++17"

    # Remove stale coverage.dat before running so an older pass can never mask a missing file
    for stale_cov in (bdir / "coverage.dat", bdir / "logs" / "coverage.dat"):
        if stale_cov.exists():
            stale_cov.unlink()

    cov_post = ""
    if use_cov:
        cov_post = (
            f"; if [ -f {bdir_q}/coverage.dat ]; then "
            f"verilator_coverage --annotate {bdir_q}/cov_ann {bdir_q}/coverage.dat >/dev/null 2>&1 || true; "
            f"fi"
        )

    bash_cmd = (
        f"set -euo pipefail; "
        f"verilator --cc --exe --build -j \"$(nproc)\" {opt_lvl} {cov_flags} {split_flags} {v_params} "
        f"--default-language 1364-2001 -Wno-DECLFILENAME "
        f"--Mdir {bdir_q} --top-module {top_q} {rtl_q} {tb_q} "
        f"-CFLAGS '{cflags}'; "
        f"cd {bdir_q} && ./V{args.top} {exe_args_q}{cov_post}"
    )

    if use_wsl:
        argv = ["wsl", "-d", args.wsl_distro, "-e", "bash", "-c", bash_cmd] if args.wsl_distro else ["wsl", "-e", "bash", "-c", bash_cmd]
    else:
        argv = ["bash", "-c", bash_cmd]

    proc = subprocess.run(argv, capture_output=True, text=True, encoding="utf-8", errors="replace")
    stdout = proc.stdout or ""
    stderr = proc.stderr or ""
    if stdout.strip():
        print(stdout.strip())
    if stderr.strip():
        print(stderr.strip(), file=sys.stderr)

    result["sim_returncode"] = proc.returncode
    if proc.returncode != 0:
        msg = f"Verilator build/simulation exited with code {proc.returncode}"
        print(f"[SIM GATE FAIL] {msg}", file=sys.stderr)
        result["gate_errors"].append(msg)
        finish(3)

    # Gate 1: Inspect simulation stdout/stderr for reported errors even when TB returned 0
    log_errs = detect_log_errors(stdout + "\n" + stderr)
    result["detected_log_errors"] = log_errs[:20]
    if log_errs:
        msg = f"Simulation log reported {len(log_errs)} error line(s) despite exit code 0 (first: {log_errs[0]})"
        print(f"[SIM GATE FAIL] {msg}", file=sys.stderr)
        result["gate_errors"].append(msg)
        finish(4)

    # Gate 2: Coverage file presence and threshold enforcement
    if use_cov:
        cov_file = bdir / "coverage.dat"
        if not cov_file.exists() and (bdir / "logs" / "coverage.dat").exists():
            cov_file = bdir / "logs" / "coverage.dat"
        cov_data = parse_coverage(cov_file)
        result["coverage"] = cov_data
        if not cov_data:
            msg = "Coverage enabled (--coverage) but coverage.dat was not generated or recorded 0 points"
            print(f"[COVERAGE GATE FAIL] {msg}", file=sys.stderr)
            result["gate_errors"].append(msg)
            finish(5)

        parts = [f"{k}={v['hit']}/{v['total']} ({v['pct']:.1f}%)" for k, v in cov_data.items()]
        print(f"[COVERAGE SUMMARY] {', '.join(parts)}")

        cov_fail = False
        if args.min_line_cov > 0.0:
            got_line = float(cov_data.get("v_line", {}).get("pct", 0.0))
            if got_line < args.min_line_cov:
                msg = f"Line coverage {got_line:.1f}% < required {args.min_line_cov:.1f}%"
                print(f"[COVERAGE GATE FAIL] {msg}", file=sys.stderr)
                result["gate_errors"].append(msg)
                cov_fail = True
        if args.min_branch_cov > 0.0:
            got_br = float(cov_data.get("v_branch", {}).get("pct", 0.0))
            if got_br < args.min_branch_cov:
                msg = f"Branch coverage {got_br:.1f}% < required {args.min_branch_cov:.1f}%"
                print(f"[COVERAGE GATE FAIL] {msg}", file=sys.stderr)
                result["gate_errors"].append(msg)
                cov_fail = True
        if cov_fail:
            finish(6)

    finish(0)


if __name__ == "__main__":
    main()
