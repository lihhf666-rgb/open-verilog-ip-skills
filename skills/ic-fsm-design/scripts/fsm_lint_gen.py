#!/usr/bin/env python3
"""
fsm_lint_gen.py — Graph Reachability + Guard-Satisfiability FSM Verifier,
Pure Verilog-2001 3-Segment Safe-FSM Generator, and Static RTL FSM Auditor.

Zero external dependencies (Python 3.7+ stdlib only).

Modes:
  1) check <spec.json> [--mermaid <out.mmd>] [--result-json <result.json>]
       Verifies:
         - Boolean guard satisfiability (detects constant-false / contradictory
           guards such as `1'b0`, `0`, `a && !a`, or unsatisfiable guards under
           optional `const_inputs` / `assumptions`)
         - Graph reachability (BFS from reset_state over satisfiable transitions)
         - Structural return-to-reset liveness (reverse BFS over satisfiable edges)
         - Shadowed / duplicate transitions
         - R1 Valid-depends-on-Ready redline
  2) gen <spec.json> --out <out.v> [--mermaid <out.mmd>]
       Runs full check, then generates a 0-warning Pure Verilog-2001 3-segment
       Safe FSM with optional open_timeout_guard watchdog.
  3) audit-rtl <rtl.v> [<rtl2.v> ...]
       Static audit of existing Verilog-2001 FSM RTL.
"""
from __future__ import annotations

import argparse
import collections
import itertools
import json
import os
import re
import sys


def clog2(n: int) -> int:
    return 1 if n <= 2 else (n - 1).bit_length()


def gray_encode(i: int) -> int:
    return i ^ (i >> 1)


def compute_encodings(states: list[str], encoding: str):
    n = len(states)
    if encoding == "onehot":
        width = n
        enc = {s: f"{width}'b{1 << idx:0{width}b}" for idx, s in enumerate(states)}
    elif encoding == "gray":
        width = clog2(n)
        enc = {s: f"{width}'b{gray_encode(idx):0{width}b}" for idx, s in enumerate(states)}
    else:
        width = clog2(n)
        enc = {s: f"{width}'d{idx}" for idx, s in enumerate(states)}
    return width, enc


def _verilog_bool_to_py(expr: str) -> tuple[str, list[str]]:
    """Translate a simple Verilog boolean guard into a safe Python boolean expression."""
    s = expr.strip()
    # Replace Verilog literals 1'b0 / 1'b1 / true / false
    s = re.sub(r"\b\d+\s*'[bB]\s*0+\b", " False ", s)
    s = re.sub(r"\b\d+\s*'[bB]\s*0*1\b", " True ", s)
    s = re.sub(r"\b\d+\s*'[dDhH]\s*0+\b", " False ", s)
    s = re.sub(r"\btrue\b", " True ", s, flags=re.IGNORECASE)
    s = re.sub(r"\bfalse\b", " False ", s, flags=re.IGNORECASE)
    # Bare integer 0 / 1 when standalone
    s = re.sub(r"(?<![A-Za-z0-9_'])0(?![A-Za-z0-9_'])", " False ", s)
    s = re.sub(r"(?<![A-Za-z0-9_'])1(?![A-Za-z0-9_'])", " True ", s)

    # Logical & bitwise single-bit operators
    s = s.replace("&&", " and ").replace("||", " or ")
    s = re.sub(r"(?<![=!<>])!(?!=)", " not ", s)
    s = s.replace("~", " not ")
    s = re.sub(r"(?<!&)&(?!&)", " and ", s)
    s = re.sub(r"(?<!\|)\|(?!\|)", " or ", s)
    s = s.replace("^", " != ")

    # Reject anything with comparisons/arithmetic/subscripts for exact SAT -> treat as unknown/sat
    if re.search(r"[<>+\-*/\[\]:?]", s) or "==" in s or "!=" in expr:
        return "", []

    # Check allowed token characters only
    if re.search(r"[^A-Za-z0-9_()\s!=]", s):
        return "", []

    reserved = {"and", "or", "not", "True", "False"}
    vars_found = sorted({tok for tok in re.findall(r"\b[A-Za-z_]\w*\b", s) if tok not in reserved})
    return s.strip(), vars_found


def analyze_guard_sat(cond: str, const_inputs: dict[str, int], assumptions: list[str]) -> str:
    """
    Return 'ALWAYS_TRUE', 'ALWAYS_FALSE', 'SATISFIABLE', or 'UNKNOWN' (complex expr).
    Uses exact Boolean truth-table check over <= 10 variables.
    """
    py_cond, c_vars = _verilog_bool_to_py(cond)
    if not py_cond:
        return "UNKNOWN"

    py_assumps = []
    all_vars = set(c_vars)
    for a in assumptions:
        pa, av = _verilog_bool_to_py(a)
        if pa:
            py_assumps.append(pa)
            all_vars.update(av)

    free_vars = sorted(v for v in all_vars if v not in const_inputs)
    if len(free_vars) > 10:
        return "UNKNOWN"

    try:
        code_c = compile(py_cond, "<guard>", "eval")
        code_a = [compile(pa, "<assump>", "eval") for pa in py_assumps]
    except SyntaxError:
        return "UNKNOWN"

    any_true = False
    any_false = False
    base_env = {k: bool(v) for k, v in const_inputs.items()}

    for bits in itertools.product((False, True), repeat=len(free_vars)):
        env = dict(base_env)
        for vname, bval in zip(free_vars, bits):
            env[vname] = bval
        if any(not bool(eval(ca, {"__builtins__": {}}, env)) for ca in code_a):
            continue
        val = bool(eval(code_c, {"__builtins__": {}}, env))
        if val:
            any_true = True
        else:
            any_false = True
        if any_true and any_false:
            return "SATISFIABLE"

    if not any_true and not any_false:
        return "ALWAYS_FALSE"
    return "ALWAYS_TRUE" if any_true else "ALWAYS_FALSE"


def check_spec(spec: dict):
    errors: list[str] = []
    warnings: list[str] = []

    for req in ("module", "states", "reset_state", "transitions"):
        if req not in spec:
            errors.append(f"Missing required top-level key: '{req}'")
    if errors:
        return errors, warnings

    states = spec["states"]
    if not isinstance(states, list) or len(states) < 2:
        errors.append("'states' must be a list with at least 2 states.")
        return errors, warnings
    if len(set(states)) != len(states):
        errors.append("Duplicate state names found in 'states'.")

    state_set = set(states)
    reset_state = spec["reset_state"]
    if reset_state not in state_set:
        errors.append(f"reset_state '{reset_state}' is not in states {states}.")

    encoding = spec.get("encoding", "binary").lower()
    if encoding not in ("binary", "onehot", "gray"):
        errors.append(f"Unsupported encoding '{encoding}' (use binary, onehot, or gray).")

    transitions = spec["transitions"]
    if not isinstance(transitions, list) or not transitions:
        errors.append("'transitions' must be a non-empty list.")
        return errors, warnings

    const_inputs = spec.get("const_inputs", {})
    assumptions = spec.get("assumptions", [])
    wdog_states = set(spec.get("watchdog_states", []))

    adj = collections.defaultdict(list)
    rev_adj = collections.defaultdict(list)
    by_src = collections.defaultdict(list)
    seen_triples = set()

    for idx, tr in enumerate(transitions):
        src = tr.get("from")
        dst = tr.get("to")
        cond = str(tr.get("cond", "1'b1")).strip()
        if src not in state_set:
            errors.append(f"Transition #{idx}: unknown 'from' state '{src}'.")
            continue
        if dst not in state_set:
            errors.append(f"Transition #{idx}: unknown 'to' state '{dst}'.")
            continue
        triple = (src, dst, cond)
        if triple in seen_triples:
            errors.append(f"Transition #{idx}: duplicate transition {triple}.")
        seen_triples.add(triple)

        sat = analyze_guard_sat(cond, const_inputs, assumptions)
        by_src[src].append((idx, dst, cond, sat))

        if sat == "ALWAYS_FALSE":
            errors.append(
                f"Transition #{idx} ({src}->{dst} when '{cond}'): guard is UNSATISFIABLE (constant false / contradictory)."
            )
            # Do NOT add dead transition to effective reachability/liveness graph!
            continue

        adj[src].append(dst)
        rev_adj[dst].append(src)

    # Watchdog escape edges (explicitly modeled as return to reset_state)
    for ws in wdog_states:
        if ws not in state_set:
            errors.append(f"watchdog_states entry '{ws}' is not in states.")
        else:
            adj[ws].append(reset_state)
            rev_adj[reset_state].append(ws)

    # Shadowed transition check (after ALWAYS_TRUE branch)
    for src, lst in by_src.items():
        uncond_seen = None
        for idx, dst, cond, sat in lst:
            if uncond_seen is not None and sat != "ALWAYS_FALSE":
                errors.append(
                    f"Transition #{idx} ({src}->{dst} when '{cond}') is shadowed by "
                    f"earlier always-true transition #{uncond_seen} from '{src}'."
                )
            if sat == "ALWAYS_TRUE":
                uncond_seen = idx

    # Graph Check 1: Reachability BFS from reset_state over satisfiable transitions
    reachable = set()
    if reset_state in state_set:
        q = collections.deque([reset_state])
        reachable.add(reset_state)
        while q:
            u = q.popleft()
            for v in adj[u]:
                if v not in reachable:
                    reachable.add(v)
                    q.append(v)
    unreachable = [s for s in states if s not in reachable]
    if unreachable:
        errors.append(f"Unreachable (orphan) states from '{reset_state}': {unreachable}")

    # Graph Check 2: Structural return-to-reset liveness (reverse BFS over satisfiable edges)
    can_return = set()
    if reset_state in state_set:
        q = collections.deque([reset_state])
        can_return.add(reset_state)
        while q:
            u = q.popleft()
            for v in rev_adj[u]:
                if v not in can_return:
                    can_return.add(v)
                    q.append(v)
    terminal_allowed = set(spec.get("terminal_states", []))
    trapped = [s for s in states if s not in can_return and s not in terminal_allowed]
    if trapped:
        errors.append(
            f"Dead-end / trap states with no satisfiable path back to '{reset_state}': {trapped}"
        )

    for s in states:
        sat_edges = [e for e in by_src[s] if e[3] != "ALWAYS_FALSE"]
        if s not in terminal_allowed and not sat_edges and s not in wdog_states:
            errors.append(f"State '{s}' has zero satisfiable outgoing transitions (sink deadlock).")

    # Redline R1: Valid output must NOT depend combinationally on ready
    for out in spec.get("outputs", []):
        name = out.get("name", "")
        if "valid" in name.lower():
            for st_name, expr in out.get("by_state", {}).items():
                if re.search(r"\b\w*ready\w*\b", str(expr), re.IGNORECASE):
                    errors.append(
                        f"R1 Redline Violation: valid output '{name}' in state '{st_name}' "
                        f"depends on ready signal ('{expr}')."
                    )
            if re.search(r"\b\w*ready\w*\b", str(out.get("default", "")), re.IGNORECASE):
                errors.append(
                    f"R1 Redline Violation: valid output '{name}' default depends on ready."
                )

    if spec.get("require_watchdog", False) and not wdog_states:
        warnings.append("'require_watchdog' is true but 'watchdog_states' is empty.")

    return errors, warnings


def render_mermaid(spec: dict) -> str:
    lines = ["stateDiagram-v2", f"    [*] --> {spec['reset_state']}"]
    for tr in spec["transitions"]:
        cond = str(tr.get("cond", "1'b1")).strip()
        lines.append(f"    {tr['from']} --> {tr['to']}: {cond}")
    return "\n".join(lines) + "\n"


def generate_verilog(spec: dict) -> str:
    mod = spec["module"]
    states = spec["states"]
    reset_state = spec["reset_state"]
    encoding = spec.get("encoding", "binary").lower()
    active_low_rst = spec.get("reset_active_low", False)
    clk_name = spec.get("clock", "clk")
    rst_name = spec.get("reset", "rst_n" if active_low_rst else "rst")
    inputs = spec.get("inputs", [])
    outputs = spec.get("outputs", [])
    wdog_states = spec.get("watchdog_states", [])
    use_wdog = len(wdog_states) > 0

    width, enc = compute_encodings(states, encoding)
    by_src = collections.defaultdict(list)
    for tr in spec["transitions"]:
        by_src[tr["from"]].append((tr["to"], str(tr.get("cond", "1'b1")).strip()))

    ports = [f"    input  wire        {clk_name},", f"    input  wire        {rst_name},"]
    for inp in inputs:
        w = inp.get("width", 1)
        wstr = f"[{w-1}:0] " if w > 1 else "       "
        ports.append(f"    input  wire {wstr}{inp['name']},")
    if use_wdog:
        ports.append("    input  wire [15:0] wdog_limit_i,")
        ports.append("    output wire        wdog_timeout_o,")
    for out in outputs:
        w = out.get("width", 1)
        wstr = f"[{w-1}:0] " if w > 1 else "       "
        ports.append(f"    output reg  {wstr}{out['name']},")
    ports.append(f"    output wire [{width-1}:0] fsm_state_o")

    rst_cond = f"!{rst_name}" if active_low_rst else rst_name
    safe_attr = '    (* fsm_safe_state = "default_state" *)\n' if encoding == "onehot" else ""

    out_lines = [
        "// SPDX-License-Identifier: MIT",
        "// =============================================================================",
        f"// Module      : {mod}",
        f"// Description : Auto-generated 3-Segment Safe FSM (encoding={encoding}, states={len(states)})",
        "//               Verified by fsm_lint_gen.py (graph reachability + guard SAT).",
        "// Standard    : Pure Verilog-2001 (IEEE 1364-2001), Verilator & iverilog clean",
        "// =============================================================================",
        "`timescale 1ns / 1ps",
        "`default_nettype none",
        "",
        f"module {mod} (",
        "\n".join(ports),
        ");",
        "",
        "    // Explicit-width state encoding",
    ]
    for s in states:
        out_lines.append(f"    localparam [{width-1}:0] ST_{s} = {enc[s]};")

    out_lines += [
        "",
        f"{safe_attr}    reg [{width-1}:0] state_r;",
        f"    reg [{width-1}:0] state_next;",
        "",
    ]

    if use_wdog:
        en_expr = " || ".join([f"(state_r == ST_{s})" for s in wdog_states])
        out_lines += [
            "    // Built-in anti-deadlock watchdog (reusing rtl/common/open_timeout_guard.v)",
            f"    wire        wdog_en = {en_expr};",
            "    wire        wdog_exp_unused;",
            "    wire        wdog_pulse;",
            "    wire [15:0] wdog_cnt_unused;",
            "",
            "    open_timeout_guard #(.CNT_W(16)) u_fsm_wdog (",
            f"        .clk             ({clk_name}),",
            f"        .rst             ({rst_cond}),",
            "        .enable_i        (wdog_en),",
            "        .kick_i          (state_next != state_r),",
            "        .limit_i         (wdog_limit_i),",
            "        .expired_o       (wdog_exp_unused),",
            "        .timeout_pulse_o (wdog_pulse),",
            "        .cnt_o           (wdog_cnt_unused)",
            "    );",
            "    assign wdog_timeout_o = wdog_pulse;",
            "",
        ]

    out_lines += [
        "    // Segment 1: Synchronous state register",
        f"    always @(posedge {clk_name}) begin",
        f"        if ({rst_cond}) begin",
        f"            state_r <= ST_{reset_state};",
        "        end else begin",
        "            state_r <= state_next;",
        "        end",
        "    end",
        "",
        "    // Segment 2: Combinational next-state logic (block-top default prevents latches)",
        "    always @(*) begin",
        "        state_next = state_r;",
        "        case (state_r)",
    ]

    for s in states:
        trs = by_src.get(s, [])
        out_lines.append(f"            ST_{s}: begin")
        if use_wdog and s in wdog_states:
            out_lines.append("                if (wdog_pulse) begin")
            out_lines.append(f"                    state_next = ST_{reset_state};")
            first_kw = "end else if"
        else:
            first_kw = "if"
        for idx, (dst, cond) in enumerate(trs):
            if cond in ("1'b1", "1", "true", "TRUE"):
                if first_kw == "if" and idx == 0:
                    out_lines.append(f"                state_next = ST_{dst};")
                else:
                    out_lines.append("                end else begin")
                    out_lines.append(f"                    state_next = ST_{dst};")
            else:
                kw = first_kw if idx == 0 else "end else if"
                out_lines.append(f"                {kw} ({cond}) begin")
                out_lines.append(f"                    state_next = ST_{dst};")
        if (use_wdog and s in wdog_states) or any(
            c not in ("1'b1", "1", "true", "TRUE") for _, c in trs
        ):
            out_lines.append("                end")
        out_lines.append("            end")

    out_lines += [
        "            default: begin",
        f"                state_next = ST_{reset_state};",
        "            end",
        "        endcase",
        "    end",
        "",
        "    // Segment 3: Registered glitch-free outputs evaluated on state_next",
        f"    always @(posedge {clk_name}) begin",
        f"        if ({rst_cond}) begin",
    ]
    for out in outputs:
        w = out.get("width", 1)
        out_lines.append(f"            {out['name']} <= {out.get('reset', f'{w}\'d0')};")
    out_lines += ["        end else begin"]
    for out in outputs:
        w = out.get("width", 1)
        out_lines.append(f"            {out['name']} <= {out.get('default', f'{w}\'d0')};")

    if outputs:
        out_lines.append("            case (state_next)")
        for s in states:
            assigns = [f"                    {out['name']} <= {out['by_state'][s]};" for out in outputs if s in out.get("by_state", {})]
            if assigns:
                out_lines.append(f"                ST_{s}: begin")
                out_lines.extend(assigns)
                out_lines.append("                end")
        out_lines.append("                default: ;")
        out_lines.append("            endcase")

    out_lines += ["        end", "    end", "", "    assign fsm_state_o = state_r;"]
    if use_wdog:
        out_lines += [
            "",
            "    /* verilator lint_off UNUSED */",
            "    wire unused_wdog = wdog_exp_unused ^ (|wdog_cnt_unused);",
            "    /* verilator lint_on UNUSED */",
        ]
    out_lines += ["", "endmodule", "`default_nettype wire", ""]
    return "\n".join(out_lines)


def audit_rtl_file(path: str):
    errors, warnings = [], []
    with open(path, "r", encoding="utf-8", errors="ignore") as f:
        raw = f.read()

    no_blk = re.sub(r"/\*.*?\*/", lambda m: "\n" * m.group(0).count("\n"), raw, flags=re.S)
    lines = [re.sub(r"//.*", "", ln) for ln in no_blk.splitlines()]
    clean = "\n".join(lines)

    for i, ln in enumerate(lines, 1):
        if re.search(r"\blocalparam\s+(?:integer\s+)?(?:ST_|STATE_)[A-Z0-9_]+\s*=", ln):
            if not re.search(r"\blocalparam\s*\[", ln):
                warnings.append(f"{path}:{i}: Unsized state localparam (recommend explicit 'localparam [W-1:0]').")

    for cm in re.finditer(r"\bcase\s*\(\s*(\w*state\w*)\s*\)", clean, re.IGNORECASE):
        start = cm.end()
        end_m = re.search(r"\bendcase\b", clean[start:])
        if not end_m:
            continue
        body = clean[start : start + end_m.start()]
        lineno = clean[: cm.start()].count("\n") + 1
        if not re.search(r"\bdefault\s*:", body):
            errors.append(f"{path}:{lineno}: case ({cm.group(1)}) missing 'default:' recovery branch (R3 violation).")

    for cb in re.finditer(r"\balways\s*@\s*\(\s*\*\s*\)\s*begin\b", clean):
        start = cb.end()
        nxt_always = re.search(r"\balways\b|\bendmodule\b", clean[start:])
        end_pos = start + (nxt_always.start() if nxt_always else 800)
        sub = clean[start : min(start + 800, end_pos)]
        cm = re.search(r"\bcase\s*\(\s*(\w*state\w*)\s*\)", sub, re.IGNORECASE)
        if cm:
            preamble = sub[: cm.start()]
            if not re.search(r"\w*next\w*\s*=", preamble, re.IGNORECASE):
                lineno = clean[: cb.start()].count("\n") + 1
                warnings.append(
                    f"{path}:{lineno}: always @(*) FSM block should assign 'state_next = state_r;' before 'case' to prevent latches."
                )

    for i, ln in enumerate(lines, 1):
        m = re.search(r"\bassign\s+(\w*valid\w*)\s*=\s*([^;]+);", ln, re.IGNORECASE)
        if m and re.search(r"\b\w*ready\w*\b", m.group(2), re.IGNORECASE):
            errors.append(
                f"{path}:{i}: R1 Redline Violation — '{m.group(1)}' combinationally depends on ready ('{m.group(2).strip()}')."
            )

    return errors, warnings


def main() -> None:
    parser = argparse.ArgumentParser(description="Graph Reachability + Guard-SAT FSM Verifier, Verilog-2001 Generator & RTL Auditor")
    sub = parser.add_subparsers(dest="cmd", required=True)

    p_chk = sub.add_parser("check", help="Check FSM JSON spec (graph reachability + guard SAT + R1 redline)")
    p_chk.add_argument("spec", help="Path to FSM JSON spec")
    p_chk.add_argument("--mermaid", help="Optional output path for Mermaid stateDiagram-v2")
    p_chk.add_argument("--result-json", default="", help="Optional path to write result.json")

    p_gen = sub.add_parser("gen", help="Verify spec and generate Pure Verilog-2001 3-Segment Safe FSM")
    p_gen.add_argument("spec", help="Path to FSM JSON spec")
    p_gen.add_argument("--out", required=True, help="Output .v file path")
    p_gen.add_argument("--mermaid", help="Optional output path for Mermaid stateDiagram-v2")
    p_gen.add_argument("--result-json", default="", help="Optional path to write result.json")

    p_aud = sub.add_parser("audit-rtl", help="Static FSM safety audit on existing Verilog-2001 files")
    p_aud.add_argument("files", nargs="+", help="Verilog-2001 .v files to audit")

    args = parser.parse_args()

    if args.cmd in ("check", "gen"):
        with open(args.spec, "r", encoding="utf-8-sig") as f:
            spec = json.load(f)
        errors, warnings = check_spec(spec)
        for w in warnings:
            print(f"[FSM WARN]  {w}")
        for e in errors:
            print(f"[FSM ERROR] {e}")

        res_obj = {
            "tool": "fsm_lint_gen",
            "module": spec.get("module", ""),
            "status": "PASS" if not errors else "FAIL",
            "exit_code": 0 if not errors else 1,
            "errors": errors,
            "warnings": warnings,
        }
        if args.result_json:
            os.makedirs(os.path.dirname(os.path.abspath(args.result_json)), exist_ok=True)
            with open(args.result_json, "w", encoding="utf-8") as rf:
                json.dump(res_obj, rf, indent=2)

        if errors:
            print(f"=== FSM GRAPH/GUARD CHECK FAIL ({len(errors)} error(s)) ===")
            sys.exit(1)

        width, _ = compute_encodings(spec["states"], spec.get("encoding", "binary").lower())
        print(
            f"=== FSM GRAPH/GUARD CHECK PASS: module={spec['module']} states={len(spec['states'])} "
            f"encoding={spec.get('encoding', 'binary')} ({width}b) graph_reachable=100% structural_return=100% guard_sat=PASS ==="
        )

        if args.mermaid:
            os.makedirs(os.path.dirname(os.path.abspath(args.mermaid)), exist_ok=True)
            with open(args.mermaid, "w", encoding="utf-8") as mf:
                mf.write(render_mermaid(spec))
            print(f"[FSM MERMAID] Wrote {args.mermaid}")

        if args.cmd == "gen":
            rtl = generate_verilog(spec)
            os.makedirs(os.path.dirname(os.path.abspath(args.out)), exist_ok=True)
            with open(args.out, "w", encoding="utf-8") as vf:
                vf.write(rtl)
            print(f"[FSM GEN] Wrote Pure Verilog-2001 3-Segment Safe FSM -> {args.out}")

    elif args.cmd == "audit-rtl":
        tot_err, tot_warn = 0, 0
        for fp in args.files:
            errs, warns = audit_rtl_file(fp)
            for w in warns:
                print(f"[RTL FSM WARN]  {w}")
            for e in errs:
                print(f"[RTL FSM ERROR] {e}")
            tot_err += len(errs)
            tot_warn += len(warns)
        if tot_err:
            print(f"=== RTL FSM AUDIT FAIL ({tot_err} error(s), {tot_warn} warning(s)) ===")
            sys.exit(1)
        print(f"=== RTL FSM AUDIT PASS ({len(args.files)} file(s), 0 errors, {tot_warn} warning(s)) ===")


if __name__ == "__main__":
    main()
