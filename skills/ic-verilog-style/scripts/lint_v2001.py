#!/usr/bin/env python3
"""
Cross-Platform Pure Verilog-2001 Dual-Lint Runner (Verilator 1364-2001 + Icarus Verilog -g2001)
with optional Parameter Override (--params) and Yosys Generic Synthesis Portability Check (--yosys).

Usage:
  python skills/ic-verilog-style/scripts/lint_v2001.py --top <TOP> --rtl rtl/<ip>.v [--params DATA_W=64 DEPTH=16] [--yosys]
"""
from __future__ import annotations

import argparse
import os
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


def run_shell(cmd: str, use_wsl: bool, wsl_distro: str) -> subprocess.CompletedProcess[str]:
    if use_wsl:
        argv = ["wsl", "-d", wsl_distro, "-e", "bash", "-c", cmd] if wsl_distro else ["wsl", "-e", "bash", "-c", cmd]
    else:
        argv = ["bash", "-c", cmd]
    return subprocess.run(argv, capture_output=True, text=True, encoding="utf-8", errors="replace")


def main() -> None:
    ap = argparse.ArgumentParser(description="Run strict Verilog-2001 lint via Verilator + iverilog (+ optional Yosys).")
    ap.add_argument("--top", required=True, help="Top module name")
    ap.add_argument("--rtl", nargs="+", required=True, help="List of .v source files")
    ap.add_argument("--params", nargs="*", default=[], help="Optional parameter overrides KEY=VAL for parameter-sweep checks")
    ap.add_argument("--yosys", action="store_true", help="Also run Yosys generic synthesis check (requires yosys on PATH)")
    ap.add_argument("--wsl-distro", default=os.environ.get("WSL_DISTRO", ""), help="Optional WSL distro name on Windows")
    args = ap.parse_args()

    use_wsl = (os.name == "nt")
    rtl_paths = []
    for f in args.rtl:
        p = Path(f)
        if not p.exists():
            print(f"[LINT FAIL] File not found: {p.resolve()}", file=sys.stderr)
            sys.exit(2)
        rtl_paths.append(to_posix_path(p, use_wsl))

    quoted = " ".join(shlex.quote(x) for x in rtl_paths)
    top_q = shlex.quote(args.top)

    v_params = " ".join(f"-G{shlex.quote(kv)}" for kv in args.params)
    i_params = " ".join(f"-P{args.top}.{shlex.quote(kv)}" for kv in args.params)

    # 1. Verilator strict 1364-2001 lint
    v_cmd = f"verilator --lint-only -Wall -Wno-DECLFILENAME --default-language 1364-2001 {v_params} --top-module {top_q} {quoted}"
    p1 = run_shell(v_cmd, use_wsl, args.wsl_distro)
    if p1.returncode != 0 or (p1.stderr and ("%Warning" in p1.stderr or "%Error" in p1.stderr)):
        print("[LINT FAIL] Verilator 1364-2001 lint reported errors/warnings:")
        if p1.stdout:
            print(p1.stdout.strip())
        if p1.stderr:
            print(p1.stderr.strip())
        sys.exit(1)
    print("[LINT PASS] Verilator --lint-only -Wall --default-language 1364-2001: 0 warnings")

    # 2. Icarus Verilog strict 2001 4-state check
    i_cmd = f"iverilog -g2001 -Wall {i_params} -s {top_q} -o /tmp/lint_{args.top}.vvp {quoted} && rm -f /tmp/lint_{args.top}.vvp"
    p2 = run_shell(i_cmd, use_wsl, args.wsl_distro)
    combined = (p2.stdout or "") + (p2.stderr or "")
    if p2.returncode != 0 or "warning:" in combined.lower() or "error:" in combined.lower():
        print("[LINT FAIL] iverilog -g2001 -Wall reported errors/warnings:")
        print(combined.strip())
        sys.exit(1)
    print("[LINT PASS] iverilog -g2001 -Wall: 0 warnings")

    # 3. Optional Yosys cross-platform generic synthesis check
    if args.yosys:
        chparam = ""
        for kv in args.params:
            if "=" in kv:
                k, v = kv.split("=", 1)
                chparam += f"chparam -set {k} {v} {args.top}; "
        y_cmd = f"yosys -q -p \"read_verilog -sv=0 {quoted}; {chparam}hierarchy -check -top {args.top}; proc; opt; check -assert\""
        p3 = run_shell(y_cmd, use_wsl, args.wsl_distro)
        if p3.returncode != 0:
            print("[LINT FAIL] Yosys generic synthesis check failed:")
            print(((p3.stdout or "") + "\n" + (p3.stderr or "")).strip())
            sys.exit(1)
        print("[LINT PASS] Yosys generic synthesis (hierarchy/proc/opt/check -assert): PASS")

    print("=== DUAL VERILOG-2001 LINT PASS ===")


if __name__ == "__main__":
    main()
