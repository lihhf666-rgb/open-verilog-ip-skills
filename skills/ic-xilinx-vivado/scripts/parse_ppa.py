#!/usr/bin/env python3
"""Parse Vivado utilization.rpt and timing_summary.rpt into structured PPA metrics."""
import argparse
import json
import re


def parse_util(path: str):
    res = {"lut": 0, "ff": 0, "latch": 0, "bram": 0.0, "dsp": 0}
    with open(path, "r", encoding="utf-8", errors="ignore") as f:
        text = f.read()

    patterns = [
        ("lut", r"\|\s*Slice LUTs\*?\s*\|\s*(\d+)\s*\|"),
        ("ff", r"\|\s*Register as Flip Flop\s*\|\s*(\d+)\s*\|"),
        ("latch", r"\|\s*Register as Latch\s*\|\s*(\d+)\s*\|"),
        ("bram", r"\|\s*Block RAM Tile\s*\|\s*([\d.]+)\s*\|"),
        ("dsp", r"\|\s*DSPs\s*\|\s*(\d+)\s*\|"),
    ]
    for key, pat in patterns:
        m = re.search(pat, text)
        if m:
            res[key] = float(m.group(1)) if key == "bram" else int(m.group(1))
    return res


def parse_timing(path: str):
    res = {"wns_ns": None, "tns_ns": None, "whs_ns": None, "logic_levels": None, "period_ns": None, "est_fmax_mhz": None}
    with open(path, "r", encoding="utf-8", errors="ignore") as f:
        text = f.read()

    # Extract WNS / TNS / WHS from Design Timing Summary table
    m = re.search(
        r"WNS\(ns\)\s+TNS\(ns\).*?\n\s*-+.*?\n\s*([-+]?[\d.]+|NA)\s+([-+]?[\d.]+|NA)\s+\d+\s+\d+\s+([-+]?[\d.]+|NA)",
        text,
        re.DOTALL,
    )
    if m:
        if m.group(1) != "NA":
            res["wns_ns"] = float(m.group(1))
        if m.group(2) != "NA":
            res["tns_ns"] = float(m.group(2))
        if m.group(3) != "NA":
            res["whs_ns"] = float(m.group(3))

    # Extract target clock period
    mc = re.search(r"sys_clk\s+\{[^}]+\}\s+([\d.]+)\s+([\d.]+)", text)
    if mc:
        res["period_ns"] = float(mc.group(1))

    # Extract worst path logic levels
    ml = re.search(r"Logic Levels:\s*(\d+)", text)
    if ml:
        res["logic_levels"] = int(ml.group(1))

    if res["period_ns"] is not None and res["wns_ns"] is not None:
        eff_period = res["period_ns"] - res["wns_ns"]
        if eff_period > 0:
            res["est_fmax_mhz"] = round(1000.0 / eff_period, 1)
    return res


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--util", required=True, help="Path to utilization.rpt")
    ap.add_argument("--timing", required=True, help="Path to timing_summary.rpt")
    ap.add_argument("--name", default="IP", help="Label name")
    ap.add_argument("--json", action="store_true", help="Print JSON output")
    args = ap.parse_args()

    u = parse_util(args.util)
    t = parse_timing(args.timing)
    out = {"name": args.name, **u, **t}
    if args.json:
        print(json.dumps(out, indent=2))
    else:
        wns = f"{t['wns_ns']:.3f}" if t["wns_ns"] is not None else "N/A"
        fmax = f"{t['est_fmax_mhz']:.1f} MHz" if t["est_fmax_mhz"] is not None else "N/A"
        lvl = str(t["logic_levels"]) if t["logic_levels"] is not None else "N/A"
        print(
            f"| {args.name} | {u['lut']} | {u['ff']} | {u['latch']} | {u['bram']} | {u['dsp']} | {wns} ns | {fmax} | {lvl} |"
        )


if __name__ == "__main__":
    main()
