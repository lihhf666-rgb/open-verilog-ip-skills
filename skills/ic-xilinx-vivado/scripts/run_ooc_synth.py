#!/usr/bin/env python3
"""
Portable Vivado Out-Of-Context (OOC) Synthesis, Post-Route Implementation (--impl),
and Sign-Off Gate Runner (--signoff: report_cdc, report_methodology, report_power)
with Non-Zero Exit Codes and Unified result.json Output.

Tool discovery:
  Uses VIVADO_BIN if set; otherwise resolves vivado.bat / vivado.cmd / vivado
  via shutil.which() so Windows PATH lookup succeeds without manual path overrides.

Exit codes:
  0 : Vivado run, required reports, timing (WNS>=0, WHS>=0), latch==0, and CDC gates passed
  1 : Vivado execution error
  2 : Missing input file or missing required report file
  3 : Timing violation (WNS < 0 or WHS < 0) unless --allow-timing-fail
  4 : Latch inference detected (Latch > 0 or TIMING-20)
  5 : CDC Critical/Unsafe violation unless --allow-cdc-fail
"""
from __future__ import annotations

import argparse
import json
import os
import re
import shutil
import subprocess
import sys
from pathlib import Path

PARSE_PPA = Path(__file__).resolve().parent / "parse_ppa.py"


def resolve_vivado_bin(explicit: str = "") -> str:
    cand = explicit or os.environ.get("VIVADO_BIN", "").strip()
    if cand:
        p = Path(cand)
        if p.is_file():
            return str(p)
        found = shutil.which(cand)
        if found:
            return found
        if os.name == "nt" and not cand.lower().endswith((".bat", ".cmd", ".exe")):
            for ext in (".bat", ".cmd", ".exe"):
                found = shutil.which(cand + ext)
                if found:
                    return found
        return cand

    names = ["vivado.bat", "vivado.cmd", "vivado.exe", "vivado"] if os.name == "nt" else ["vivado"]
    for name in names:
        found = shutil.which(name)
        if found:
            return found
    return "vivado.bat" if os.name == "nt" else "vivado"


def extract_top_paths(timing_rpt: Path, max_paths: int = 3) -> list[str]:
    text = timing_rpt.read_text(encoding="utf-8", errors="replace")
    blocks = re.split(r"\n(?=Slack \(MET\)|Slack \(VIOLATED\))", text)
    summaries = []
    for blk in blocks[1 : 1 + max_paths]:
        slack = re.search(r"Slack \((MET|VIOLATED)\)\s*:\s*([-\d.]+ns)", blk)
        src = re.search(r"Source:\s*(\S+)", blk)
        dst = re.search(r"Destination:\s*(\S+)", blk)
        dly = re.search(r"Data Path Delay:\s*([\d.]+ns.*)", blk)
        lvl = re.search(r"Logic Levels:\s*(.*)", blk)
        summaries.append(
            f"  - Slack={slack.group(2) if slack else '?'} ({slack.group(1) if slack else '?'}) | "
            f"Src={src.group(1) if src else '?'} -> Dst={dst.group(1) if dst else '?'} | "
            f"Levels={lvl.group(1).strip() if lvl else '?'} | Delay={dly.group(1).strip() if dly else '?'}"
        )
    return summaries


def parse_signoff_dict(out_dir: Path) -> dict:
    info: dict = {}
    cdc_p = out_dir / "cdc.rpt"
    if cdc_p.exists():
        txt = cdc_p.read_text(encoding="utf-8", errors="replace")
        info["cdc"] = {
            "critical": len(re.findall(r"\|\s*Critical\s*\|", txt)),
            "unsafe": len(re.findall(r"\|\s*Unsafe\s*\|", txt)),
        }

    meth_p = out_dir / "methodology.rpt"
    if meth_p.exists():
        txt = meth_p.read_text(encoding="utf-8", errors="replace")
        info["methodology"] = {
            "critical_warnings": len(re.findall(r"\|\s*Critical Warning\s*\|", txt)),
            "warnings": len(re.findall(r"\|\s*Warning\s*\|", txt)),
            "latch_timing20": len(re.findall(r"TIMING-20", txt)),
        }

    pwr_p = out_dir / "power.rpt"
    if pwr_p.exists():
        txt = pwr_p.read_text(encoding="utf-8", errors="replace")
        tot = re.search(r"\|\s*Total On-Chip Power \(W\)\s*\|\s*([\d.]+)", txt)
        dyn = re.search(r"\|\s*Dynamic \(W\)\s*\|\s*([\d.]+)", txt)
        sta = re.search(r"\|\s*Device Static \(W\)\s*\|\s*([\d.]+)", txt)
        info["power"] = {
            "total_w": float(tot.group(1)) if tot else None,
            "dynamic_w": float(dyn.group(1)) if dyn else None,
            "static_w": float(sta.group(1)) if sta else None,
        }
    return info


def run_parse_ppa_json(util_rpt: Path, timing_rpt: Path, row_name: str) -> dict:
    ppa = subprocess.run(
        [sys.executable, str(PARSE_PPA), "--util", str(util_rpt), "--timing", str(timing_rpt), "--name", row_name, "--json"],
        capture_output=True,
        text=True,
        encoding="utf-8",
        errors="replace",
        check=True,
    )
    return json.loads(ppa.stdout)


def format_ppa_row(m: dict) -> str:
    wns = m.get("wns_ns")
    wns_s = f"{wns:.3f} ns" if wns is not None else "N/A"
    fmax = m.get("est_fmax_mhz")
    if wns is not None and wns < 0.0:
        fmax_s = f"FAIL (est {fmax:.1f} MHz)" if fmax is not None else "FAIL"
    else:
        fmax_s = f"{fmax:.1f} MHz" if fmax is not None else "N/A"
    lvl = str(m.get("logic_levels")) if m.get("logic_levels") is not None else "N/A"
    return f"| {m['name']} | {m['lut']} | {m['ff']} | {m['latch']} | {m['bram']} | {m['dsp']} | {wns_s} | {fmax_s} | {lvl} |"


def main() -> None:
    ap = argparse.ArgumentParser(description="Run Vivado OOC synth (+ optional Post-Route impl & sign-off) with strict gates.")
    ap.add_argument("--top", required=True, help="Top module name")
    ap.add_argument("--part", required=True, help="Target Xilinx/AMD FPGA part (e.g. xc7a100tcsg324-1)")
    ap.add_argument("--rtl", nargs="+", default=[], help="List of .v RTL files (required unless --dcp is given)")
    ap.add_argument("--dcp", default="", help="Optional existing post-synth .dcp checkpoint to run --impl on directly")
    ap.add_argument("--out-dir", required=True, help="Directory to store reports, Tcl, and result.json")
    ap.add_argument("--name", default="", help="Row name for PPA table")
    ap.add_argument("--clk", default="aclk", help="Clock port name (or comma-separated list of synchronous clocks)")
    ap.add_argument("--period", type=float, default=5.0, help="Reporting clock period in ns (default 5.0 = 200MHz)")
    ap.add_argument("--synth-period", type=float, default=0.0, help="Optional pre-synth XDC target period in ns")
    ap.add_argument("--impl", action="store_true", help="Also run opt_design -> place_design -> route_design for Post-Route timing")
    ap.add_argument("--impl-period", type=float, default=0.0, help="Optional target period in ns during place/route (defaults to --period)")
    ap.add_argument("--signoff", action="store_true", help="Also run report_cdc, report_methodology, and report_power")
    ap.add_argument("--vivado-bin", default="", help="Optional explicit Vivado executable path")
    ap.add_argument("--result-json", default="", help="Optional result.json output path (default: <out-dir>/result.json)")
    ap.add_argument("--allow-timing-fail", action="store_true", help="Do not exit non-zero on WNS < 0 (useful during Fmax sweep probing)")
    ap.add_argument("--allow-cdc-fail", action="store_true", help="Do not exit non-zero on CDC Critical/Unsafe")
    args = ap.parse_args()

    out_dir = Path(args.out_dir).resolve()
    out_dir.mkdir(parents=True, exist_ok=True)
    res_path = Path(args.result_json).resolve() if args.result_json else (out_dir / "result.json")
    row_name = args.name or out_dir.name
    do_signoff = args.signoff or args.impl
    vivado_exe = resolve_vivado_bin(args.vivado_bin)

    result: dict = {
        "tool": "run_ooc_synth",
        "top": args.top,
        "part": args.part,
        "period_ns": args.period,
        "impl": args.impl,
        "signoff_enabled": do_signoff,
        "vivado_bin": vivado_exe,
        "status": "FAIL",
        "exit_code": 1,
        "synth": None,
        "route": None,
        "signoff": {},
        "gate_errors": [],
    }

    def finish(code: int) -> None:
        result["exit_code"] = code
        result["status"] = "PASS" if code == 0 else "FAIL"
        res_path.parent.mkdir(parents=True, exist_ok=True)
        res_path.write_text(json.dumps(result, indent=2) + "\n", encoding="utf-8")
        sys.exit(code)

    clk_ports = [c.strip() for c in args.clk.split(",") if c.strip()]
    clk_get_ports = " ".join(clk_ports)

    def make_clk_cmd(period: float) -> str:
        return f"create_clock -period {period:.3f} -name sys_clk [get_ports {{{clk_get_ports}}}]"

    util_rpt = out_dir / "util.rpt"
    timing_rpt = out_dir / "timing.rpt"
    fanout_rpt = out_dir / "fanout.rpt"
    util_route_rpt = out_dir / "util_route.rpt"
    timing_route_rpt = out_dir / "timing_route.rpt"

    # Remove stale reports so a failed step can never reuse previous run artifacts
    for stale in (util_rpt, timing_rpt, util_route_rpt, timing_route_rpt,
                  out_dir / "cdc.rpt", out_dir / "methodology.rpt", out_dir / "power.rpt"):
        if stale.exists():
            stale.unlink()

    lines: list[str] = ["# Auto-generated by run_ooc_synth.py"]

    if args.dcp:
        dcp_p = Path(args.dcp).resolve()
        if not dcp_p.exists():
            msg = f"DCP not found: {dcp_p}"
            print(f"[VIVADO FAIL] {msg}", file=sys.stderr)
            result["gate_errors"].append(msg)
            finish(2)
        lines.append(f"open_checkpoint {{{dcp_p.as_posix()}}}")
        lines.append(make_clk_cmd(args.period))
        lines.append(f"report_utilization      -file {{{util_rpt.as_posix()}}}")
        lines.append(f"report_timing_summary   -file {{{timing_rpt.as_posix()}}} -max_paths 5")
    else:
        if not args.rtl:
            msg = "Provide --rtl or --dcp"
            print(f"[VIVADO FAIL] {msg}", file=sys.stderr)
            result["gate_errors"].append(msg)
            finish(2)
        for f in args.rtl:
            p = Path(f).resolve()
            if not p.exists():
                msg = f"RTL file not found: {p}"
                print(f"[VIVADO FAIL] {msg}", file=sys.stderr)
                result["gate_errors"].append(msg)
                finish(2)
            lines.append(f"read_verilog {{{p.as_posix()}}}")
        if args.synth_period > 0.0:
            xdc_path = out_dir / "pre_synth.xdc"
            xdc_path.write_text(make_clk_cmd(args.synth_period) + "\n", encoding="utf-8")
            lines.append(f"read_xdc {{{xdc_path.as_posix()}}}")
        lines.append(f"synth_design -top {args.top} -part {args.part} -mode out_of_context")
        lines.append(make_clk_cmd(args.period))
        lines.append(f"report_utilization      -file {{{util_rpt.as_posix()}}}")
        lines.append(f"report_timing_summary   -file {{{timing_rpt.as_posix()}}} -max_paths 5")
        lines.append(f"report_high_fanout_nets -file {{{fanout_rpt.as_posix()}}} -max_nets 5")

    if args.impl:
        imp_p = args.impl_period if args.impl_period > 0.0 else args.period
        lines.append(make_clk_cmd(imp_p))
        for idx_c, cp in enumerate(clk_ports):
            lines.append(f"set_property HD.CLK_SRC BUFGCTRL_X0Y{idx_c} [get_ports {{{cp}}}]")
        lines.append("opt_design")
        lines.append("place_design")
        lines.append("route_design")
        if abs(imp_p - args.period) > 1e-6:
            lines.append(make_clk_cmd(args.period))
        lines.append(f"report_utilization      -file {{{util_route_rpt.as_posix()}}}")
        lines.append(f"report_timing_summary   -file {{{timing_route_rpt.as_posix()}}} -max_paths 5")

    if do_signoff:
        lines.append(f"report_cdc              -details -file {{{(out_dir / 'cdc.rpt').as_posix()}}}")
        lines.append(f"report_methodology      -file {{{(out_dir / 'methodology.rpt').as_posix()}}}")
        lines.append(f"report_power            -file {{{(out_dir / 'power.rpt').as_posix()}}}")

    lines.append("close_design")
    lines.append("exit")

    tcl_path = out_dir / "synth_ooc.tcl"
    tcl_path.write_text("\n".join(lines) + "\n", encoding="utf-8")

    try:
        proc = subprocess.run(
            [vivado_exe, "-mode", "batch", "-nojournal", "-nolog", "-source", str(tcl_path)],
            capture_output=True,
            text=True,
            encoding="utf-8",
            errors="replace",
        )
    except FileNotFoundError as exc:
        msg = f"Vivado executable not found ('{vivado_exe}'): {exc}"
        print(f"[VIVADO FAIL] {msg}", file=sys.stderr)
        result["gate_errors"].append(msg)
        finish(1)

    if proc.returncode != 0:
        msg = f"Vivado exited with code {proc.returncode}"
        print(f"[VIVADO FAIL] {msg}")
        out_all = (proc.stdout or "") + "\n" + (proc.stderr or "")
        for line in out_all.splitlines():
            if any(k in line for k in ("ERROR:", "CRITICAL WARNING:", "WARNING: [Synth 8-327]")):
                print(" ", line)
        result["gate_errors"].append(msg)
        finish(1)

    # Gate 1: Verify all required report files exist
    required_reports = [util_rpt, timing_rpt]
    if args.impl:
        required_reports += [util_route_rpt, timing_route_rpt]
    if do_signoff:
        required_reports += [out_dir / "cdc.rpt", out_dir / "methodology.rpt", out_dir / "power.rpt"]

    missing_rpts = [str(p.name) for p in required_reports if not p.exists()]
    if missing_rpts:
        msg = f"Missing required Vivado report(s): {missing_rpts}"
        print(f"[VIVADO GATE FAIL] {msg}", file=sys.stderr)
        result["gate_errors"].append(msg)
        finish(2)

    synth_m = run_parse_ppa_json(util_rpt, timing_rpt, f"{row_name}_synth")
    result["synth"] = synth_m

    print("=== POST-SYNTH OOC PPA SUMMARY ===")
    print("| Name | LUT | FF | Latch | BRAM | DSP | WNS | Est Fmax (Formula) | Levels |")
    print(format_ppa_row(synth_m))
    print("=== POST-SYNTH TOP CRITICAL PATHS ===")
    for p_line in extract_top_paths(timing_rpt, max_paths=3):
        print(p_line)

    route_m = None
    if args.impl:
        route_m = run_parse_ppa_json(util_route_rpt, timing_route_rpt, f"{row_name}_route")
        result["route"] = route_m
        print("\n=== POST-ROUTE IMPLEMENTATION PPA SUMMARY ===")
        print("| Name | LUT | FF | Latch | BRAM | DSP | WNS | Est Fmax (Formula) | Levels |")
        print(format_ppa_row(route_m))
        whs_s = f"{route_m['whs_ns']:.3f}ns" if route_m.get("whs_ns") is not None else "N/A"
        print(f"Post-Route WHS (Hold Worst Slack): {whs_s}")
        print("=== POST-ROUTE TOP CRITICAL PATHS ===")
        for p_line in extract_top_paths(timing_route_rpt, max_paths=3):
            print(p_line)

    signoff_d = parse_signoff_dict(out_dir) if do_signoff else {}
    result["signoff"] = signoff_d
    if do_signoff:
        print("\n=== SIGNOFF SUMMARY (CDC / METHODOLOGY / POWER) ===")
        cdc = signoff_d.get("cdc", {})
        meth = signoff_d.get("methodology", {})
        pwr = signoff_d.get("power", {})
        print(f"  - CDC Sign-Off        : Critical={cdc.get('critical', '?')}, Unsafe={cdc.get('unsafe', '?')}")
        print(
            f"  - Methodology Sign-Off: CriticalWarnings={meth.get('critical_warnings', '?')}, "
            f"Warnings={meth.get('warnings', '?')}, Latch(TIMING-20)={meth.get('latch_timing20', '?')}"
        )
        print(
            f"  - Power Estimate      : Total={pwr.get('total_w', '?')} W "
            f"(Dynamic={pwr.get('dynamic_w', '?')} W, Static={pwr.get('static_w', '?')} W)"
        )

    print(f"Reports saved to: {out_dir}")

    # Strict Sign-Off Gate Enforcement
    active_m = route_m if args.impl else synth_m
    exit_code = 0

    # Gate 2: Latch check
    latch_cnt = int(active_m.get("latch", 0) or 0)
    meth_latch = int(signoff_d.get("methodology", {}).get("latch_timing20", 0) or 0)
    if latch_cnt > 0 or meth_latch > 0:
        msg = f"Latch inference detected (util latch={latch_cnt}, TIMING-20={meth_latch})"
        print(f"[VIVADO GATE FAIL] {msg}", file=sys.stderr)
        result["gate_errors"].append(msg)
        exit_code = 4

    # Gate 3: CDC Critical/Unsafe check
    cdc_crit = int(signoff_d.get("cdc", {}).get("critical", 0) or 0)
    cdc_unsafe = int(signoff_d.get("cdc", {}).get("unsafe", 0) or 0)
    if (cdc_crit > 0 or cdc_unsafe > 0) and not args.allow_cdc_fail:
        msg = f"CDC sign-off failed (Critical={cdc_crit}, Unsafe={cdc_unsafe})"
        print(f"[VIVADO GATE FAIL] {msg}", file=sys.stderr)
        result["gate_errors"].append(msg)
        if exit_code == 0:
            exit_code = 5

    # Gate 4: Timing check (WNS >= 0 and WHS >= 0)
    wns_val = active_m.get("wns_ns")
    whs_val = active_m.get("whs_ns")
    timing_fail = False
    if wns_val is not None and wns_val < 0.0:
        msg = f"Setup timing violated: WNS = {wns_val:.3f} ns < 0 (target period {args.period:.3f} ns)"
        print(f"[VIVADO GATE FAIL] {msg}", file=sys.stderr)
        result["gate_errors"].append(msg)
        timing_fail = True
    if args.impl and whs_val is not None and whs_val < 0.0:
        msg = f"Hold timing violated: WHS = {whs_val:.3f} ns < 0"
        print(f"[VIVADO GATE FAIL] {msg}", file=sys.stderr)
        result["gate_errors"].append(msg)
        timing_fail = True
    if timing_fail and not args.allow_timing_fail:
        exit_code = 3

    finish(exit_code)


if __name__ == "__main__":
    main()
