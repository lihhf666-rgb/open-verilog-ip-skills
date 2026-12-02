#!/usr/bin/env python3
"""
Parse Xilinx Vivado .xci (XML or JSON) and optional _stub.v into structured Markdown
and optional JSON summary.

Supports BOTH non-ANSI and ANSI Verilog-2001/SystemVerilog port declarations
(including `input wire`, `output reg`, `signed`, multi-port lists, and `,`/`)`/`;`
delimiters). Fails with non-zero exit code if a stub file is provided/discovered
but 0 ports are parsed or the stub module name does not match the XCI component.
"""
from __future__ import annotations

import argparse
import json
import os
import re
import sys
import xml.etree.ElementTree as ET


def parse_xci_xml(path: str):
    tree = ET.parse(path)
    root = tree.getroot()
    vlnv = ""
    comp_name = ""
    all_params = {}
    user_params = {}

    for elem in root.iter():
        tag = elem.tag.split("}")[-1]
        if tag == "componentRef":
            vendor = elem.attrib.get("{http://www.spiritconsortium.org/XMLSchema/SPIRIT/1685-2009}vendor", "")
            lib = elem.attrib.get("{http://www.spiritconsortium.org/XMLSchema/SPIRIT/1685-2009}library", "")
            name = elem.attrib.get("{http://www.spiritconsortium.org/XMLSchema/SPIRIT/1685-2009}name", "")
            ver = elem.attrib.get("{http://www.spiritconsortium.org/XMLSchema/SPIRIT/1685-2009}version", "")
            if name:
                vlnv = f"{vendor}:{lib}:{name}:{ver}"
        elif tag == "configurableElementValue":
            ref = ""
            for k, v in elem.attrib.items():
                if k.endswith("referenceId"):
                    ref = v
            if ref:
                key = ref.replace("PARAM_VALUE.", "").replace("MODELPARAM_VALUE.", "")
                all_params[key] = (elem.text or "").strip()
                if key == "Component_Name":
                    comp_name = all_params[key]
        elif tag == "configElementInfo":
            ref = ""
            src = ""
            for k, v in elem.attrib.items():
                if k.endswith("referenceId"):
                    ref = v
                elif k.endswith("valueSource"):
                    src = v
            if ref and src == "user":
                key = ref.replace("PARAM_VALUE.", "")
                user_params[key] = all_params.get(key, "")

    return vlnv, comp_name, user_params, all_params


def parse_xci_json(path: str):
    with open(path, "r", encoding="utf-8-sig") as f:
        data = json.load(f)
    inst = data.get("ip_inst", {})
    vlnv = inst.get("xci_name", "")
    params = inst.get("parameters", {})
    comp_params = params.get("component_parameters", {})
    user_params = {}
    all_params = {}
    comp_name = inst.get("xci_name", "")
    for k, v_list in comp_params.items():
        if isinstance(v_list, list) and v_list:
            entry = v_list[0]
            val = entry.get("value", "")
            all_params[k] = val
            if entry.get("value_src") == "user":
                user_params[k] = val
            if k == "Component_Name":
                comp_name = val
    return vlnv, comp_name, user_params, all_params


def strip_verilog_comments(text: str) -> str:
    text = re.sub(r"/\*.*?\*/", " ", text, flags=re.S)
    text = re.sub(r"//.*", "", text)
    return text


def parse_stub_ports(stub_path: str) -> tuple[str, list[tuple[str, str, str]]]:
    """Extract (module_name, [(port_name, direction, width), ...]) from ANSI or non-ANSI Verilog stub."""
    if not stub_path or not os.path.isfile(stub_path):
        return "", []

    with open(stub_path, "r", encoding="utf-8-sig", errors="ignore") as f:
        clean = strip_verilog_comments(f.read())

    # Remove synthesis attributes (* ... *)
    clean = re.sub(r"\(\*.*?\*\)", " ", clean, flags=re.S)

    m_mod = re.search(r"\bmodule\s+([A-Za-z_]\w*)\b", clean)
    mod_name = m_mod.group(1) if m_mod else ""

    # Match ANSI & non-ANSI declarations:
    #   input [wire|reg|logic] [signed] [W-1:0] a, b [,|)|;]
    decl_re = re.compile(
        r"\b(input|output|inout)\s+"
        r"(?:(?:wire|reg|logic)\s+)?"
        r"(?:signed\s+)?"
        r"(\[[^\]]+\]\s*)?"
        r"([A-Za-z_]\w*(?:\s*,\s*[A-Za-z_]\w*)*)"
        r"\s*(?=[,);])",
        re.MULTILINE,
    )

    ports: list[tuple[str, str, str]] = []
    seen: set[str] = set()
    for m in decl_re.finditer(clean):
        direction = m.group(1)
        width = (m.group(2) or "1-bit").strip()
        names_str = m.group(3)
        for raw_name in names_str.split(","):
            name = raw_name.strip()
            if name and name not in seen and name not in ("input", "output", "inout", "wire", "reg", "signed"):
                seen.add(name)
                ports.append((name, direction, width))

    return mod_name, ports


def main() -> None:
    ap = argparse.ArgumentParser(description="Parse Xilinx .xci and validate optional _stub.v ports.")
    ap.add_argument("xci", help="Path to .xci file")
    ap.add_argument("--stub", default="", help="Optional path to _stub.v")
    ap.add_argument("--out", default="", help="Optional output markdown file")
    ap.add_argument("--allow-name-mismatch", action="store_true", help="Do not fail if stub module name differs from Component_Name")
    args = ap.parse_args()

    if not os.path.isfile(args.xci):
        print(f"[XCI ERROR] .xci file not found: {args.xci}", file=sys.stderr)
        sys.exit(2)

    with open(args.xci, "r", encoding="utf-8-sig", errors="ignore") as f:
        head = f.read(64).lstrip()
    if head.startswith("{"):
        vlnv, comp_name, user_params, all_params = parse_xci_json(args.xci)
    else:
        vlnv, comp_name, user_params, all_params = parse_xci_xml(args.xci)

    stub_explicit = bool(args.stub)
    stub_path = args.stub
    if stub_explicit and not os.path.isfile(stub_path):
        print(f"[XCI ERROR] Explicit --stub file not found: {stub_path}", file=sys.stderr)
        sys.exit(2)

    if not stub_path and comp_name:
        base_dir = os.path.dirname(args.xci)
        cand = os.path.join(base_dir, f"{comp_name}_stub.v")
        if os.path.isfile(cand):
            stub_path = cand

    stub_mod, ports = parse_stub_ports(stub_path)

    if stub_path:
        if not stub_mod:
            print(f"[XCI ERROR] Failed to parse module header from stub: {stub_path}", file=sys.stderr)
            sys.exit(1)
        if comp_name and stub_mod != comp_name and not args.allow_name_mismatch:
            print(
                f"[XCI ERROR] Stub module name '{stub_mod}' does not match XCI Component_Name '{comp_name}'",
                file=sys.stderr,
            )
            sys.exit(1)
        if len(ports) == 0:
            print(f"[XCI ERROR] Parsed 0 ports from stub file: {stub_path}", file=sys.stderr)
            sys.exit(1)

    lines = [
        f"# XCI Parameter Summary: `{comp_name}`",
        "",
        f"- **VLNV**: `{vlnv}`",
        f"- **Source XCI**: `{args.xci}`",
        f"- **Stub Module**: `{stub_mod or 'N/A'}` ({len(ports)} ports)",
        "",
        "## User-Configured Parameters",
        "",
        "| Parameter | Value |",
        "| :--- | :--- |",
    ]
    for k in sorted(user_params.keys()):
        lines.append(f"| `{k}` | `{user_params[k]}` |")

    lines += [
        "",
        "## Exact Port List (from `_stub.v`)",
        "",
        "| Port | Direction | Width |",
        "| :--- | :--- | :--- |",
    ]
    for name, direction, width in ports:
        lines.append(f"| `{name}` | `{direction}` | `{width}` |")

    md = "\n".join(lines) + "\n"
    if args.out:
        os.makedirs(os.path.dirname(os.path.abspath(args.out)), exist_ok=True)
        with open(args.out, "w", encoding="utf-8") as f:
            f.write(md)
    print(md)


if __name__ == "__main__":
    main()
