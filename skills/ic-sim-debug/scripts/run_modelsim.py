#!/usr/bin/env python3
"""Headless ModelSim / Questa 4-State Verilog-2001 Verification Gate Runner.

Automates:
  1. vlib <work_dir>/work
  2. vlog -vlog01compat -lint <rtl...> <tb>
  3. vsim -c -lib <work_dir>/work <top> -do "[log -r /*;] run -all; quit -f"
  4. Generates <work_dir>/open_wave.do for one-click GUI waveform inspection
  5. Parses transcript for X_VIOLATION / MISMATCH / FAIL / ** Error / ** Fatal
     and writes structured result.json with source SHA-256 provenance.

Exit codes:
  0 : PASS (compilation clean, 0 errors/X-violations/mismatches, PASS banner found)
  2 : ModelSim executable not found
  3 : vlib or vlog compilation failed
  4 : Simulation failed (errors, X-violations, mismatches, or missing PASS banner)
"""

import argparse
import hashlib
import json
import os
import re
import shutil
import subprocess
import sys


def sha256_file(path: str) -> str:
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(65536), b""):
            h.update(chunk)
    return h.hexdigest()


def resolve_modelsim_bin(override_dir: str) -> str:
    if override_dir:
        return override_dir
    env_dir = os.environ.get("MODELSIM_BIN", "").strip()
    if env_dir:
        return env_dir
    which_vsim = shutil.which("vsim")
    if which_vsim:
        return os.path.dirname(os.path.abspath(which_vsim))
    return ""


def exe_path(bin_dir: str, name: str) -> str:
    suffix = ".exe" if os.name == "nt" else ""
    return os.path.join(bin_dir, name + suffix) if bin_dir else (shutil.which(name) or name)


def main() -> int:
    ap = argparse.ArgumentParser(
        description="Headless ModelSim/Questa Verilog-2001 4-state X/Z gate runner"
    )
    ap.add_argument("--top", required=True, help="Top testbench module name")
    ap.add_argument("--rtl", nargs="+", required=True, help="RTL Verilog-2001 files")
    ap.add_argument("--tb", required=True, help="4-state Verilog-2001 testbench file")
    ap.add_argument("--work-dir", default="build/modelsim_work", help="ModelSim work & log dir")
    ap.add_argument("--modelsim-dir", default="", help="Override ModelSim bin directory (or set MODELSIM_BIN)")
    ap.add_argument("--generic", action="append", default=[], metavar="NAME=VALUE",
                    help="Override top-level testbench parameter via vsim -g")
    ap.add_argument("--plusargs", nargs="*", default=[], help="Plusargs passed to vsim (KEY=VAL or FLAG)")
    ap.add_argument("--log-waves", action="store_true", help="Record full WLF waveform")
    ap.add_argument("--dut-inst", default="u_dut", help="DUT instance name for open_wave.do")
    ap.add_argument("--result-json", default="build/modelsim_work/result.json", help="Output JSON gate report")
    args = ap.parse_args()

    bin_dir = resolve_modelsim_bin(args.modelsim_dir)
    vlib = exe_path(bin_dir, "vlib")
    vlog = exe_path(bin_dir, "vlog")
    vsim = exe_path(bin_dir, "vsim")

    for exe in (vlib, vlog, vsim):
        if not os.path.isfile(exe):
            print(f"[MODELSIM FAIL] Executable not found: {exe} (set --modelsim-dir or MODELSIM_BIN)")
            return 2

    work_dir = os.path.abspath(args.work_dir)
    os.makedirs(work_dir, exist_ok=True)
    work_lib = os.path.join(work_dir, "work")
    if os.path.isdir(work_lib):
        shutil.rmtree(work_lib)

    rtl_abs = [os.path.abspath(p).replace("\\", "/") for p in args.rtl]
    tb_abs = os.path.abspath(args.tb).replace("\\", "/")

    # 1. Create clean work library
    r_vlib = subprocess.run([vlib, work_lib], cwd=work_dir, capture_output=True, text=True)
    if r_vlib.returncode != 0:
        print("[MODELSIM FAIL] vlib failed:\n", r_vlib.stdout, r_vlib.stderr)
        return 3

    # 2. Strict Verilog-2001 compile (-vlog01compat -lint)
    vlog_cmd = [vlog, "-work", work_lib, "-vlog01compat", "-lint"] + rtl_abs + [tb_abs]
    r_vlog = subprocess.run(vlog_cmd, cwd=work_dir, capture_output=True, text=True)
    vlog_log = r_vlog.stdout + "\n" + r_vlog.stderr
    vlog_log_path = os.path.join(work_dir, "vlog.log")
    with open(vlog_log_path, "w", encoding="utf-8") as f:
        f.write(vlog_log)

    if r_vlog.returncode != 0:
        print("[MODELSIM FAIL] vlog compilation failed:\n", vlog_log)
        return 3

    # 3. Headless simulation
    do_cmds = []
    if args.log_waves:
        do_cmds.append("log -r /*")
    do_cmds.extend(["run -all", "quit -f"])
    do_str = "; ".join(do_cmds)

    wlf_path = os.path.join(work_dir, "sim.wlf").replace("\\", "/")
    vsim_cmd = [vsim, "-c", "-wlf", wlf_path, "-lib", work_lib]
    vsim_cmd.extend(f"-g{g}" for g in args.generic)
    for pa in args.plusargs:
        if "=" in pa:
            k, v = pa.split("=", 1)
            if os.path.exists(v) or os.path.exists(os.path.dirname(os.path.abspath(v))):
                v = os.path.abspath(v).replace("\\", "/")
            vsim_cmd.append(f"+{k}={v}")
        else:
            vsim_cmd.append(f"+{pa}")
    vsim_cmd += [args.top, "-do", do_str]

    r_vsim = subprocess.run(vsim_cmd, cwd=work_dir, capture_output=True, text=True)
    sim_log = r_vsim.stdout + "\n" + r_vsim.stderr
    sim_log_path = os.path.join(work_dir, "vsim.log")
    with open(sim_log_path, "w", encoding="utf-8") as f:
        f.write(sim_log)

    open_wave_do = os.path.join(work_dir, "open_wave.do")
    with open(open_wave_do, "w", encoding="utf-8") as f:
        f.write(f"dataset open {wlf_path}\n")
        f.write(f"add wave -r sim:/{args.top}/{args.dut_inst}/*\n")
        f.write("wave zoom full\n")

    # 4. Parse transcript and enforce strict gate
    detected_errors = []
    for line in sim_log.splitlines():
        if re.search(r"\[(X_VIOLATION|MISMATCH|FAIL|MODELSIM FAIL)\]", line):
            detected_errors.append(line.strip())
        elif re.search(r"\*\*\s*(Error|Fatal):", line):
            detected_errors.append(line.strip())

    x_viol = 0
    mism = 0
    m_x = re.search(r"X_Violations\s*=\s*(\d+)", sim_log)
    if m_x:
        x_viol = int(m_x.group(1))
        if x_viol > 0:
            detected_errors.append(f"X_Violations={x_viol}")
    m_m = re.search(r"Mismatches\s*=\s*(\d+)", sim_log)
    if m_m:
        mism = int(m_m.group(1))
        if mism > 0:
            detected_errors.append(f"Mismatches={mism}")

    has_pass = bool(re.search(r"(\[MODELSIM PASS\]|\bPASS:)", sim_log))
    if not has_pass and not detected_errors:
        detected_errors.append("Missing [MODELSIM PASS] or PASS: banner in transcript")

    status = "PASS" if (r_vsim.returncode == 0 and not detected_errors) else "FAIL"
    exit_code = 0 if status == "PASS" else 4

    provenance = {}
    for p in list(args.rtl) + [args.tb]:
        if os.path.isfile(p):
            provenance[p.replace("\\", "/")] = sha256_file(p)

    report = {
        "tool": "modelsim",
        "bin_dir": bin_dir,
        "top": args.top,
        "status": status,
        "exit_code": exit_code,
        "vsim_returncode": r_vsim.returncode,
        "x_violations": x_viol,
        "mismatches": mism,
        "detected_errors": detected_errors[:20],
        "vlog_log": vlog_log_path,
        "vsim_log": sim_log_path,
        "wlf_path": wlf_path if args.log_waves else None,
        "source_sha256": provenance,
    }

    res_path = os.path.abspath(args.result_json)
    os.makedirs(os.path.dirname(res_path), exist_ok=True)
    with open(res_path, "w", encoding="utf-8") as f:
        json.dump(report, f, indent=2)

    print(f"[MODELSIM {status}] top={args.top} X_Violations={x_viol} Mismatches={mism} -> {res_path}")
    if detected_errors:
        for e in detected_errors[:10]:
            print("  ", e)
    return exit_code


if __name__ == "__main__":
    sys.exit(main())
