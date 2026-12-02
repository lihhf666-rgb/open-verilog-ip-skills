#!/usr/bin/env python3
"""
manifest_tool.py — Machine-Readable Common Primitive Manifest Validator,
Topological filelist.f Generator, and Parameter-Matrix Dual-Lint Runner.

Usage:
  1) Validate manifest against rtl/common/*.v:
       python skills/ic-verilog-style/scripts/manifest_tool.py validate --manifest rtl/common/manifest.json
  2) Generate dependency-ordered filelist.f for one or more modules:
       python skills/ic-verilog-style/scripts/manifest_tool.py filelist --manifest rtl/common/manifest.json \
           --modules open_axi_wr_engine open_axis_switch --out build/filelist.f
  3) Run full parameter-matrix Dual-Lint across all (or selected) primitives with result.json:
       python skills/ic-verilog-style/scripts/manifest_tool.py lint-matrix --manifest rtl/common/manifest.json \
           [--modules open_rr_arbiter open_axi_burst_gen] [--result-json build/matrix_result.json]
"""
from __future__ import annotations

import argparse
import json
import os
import re
import subprocess
import sys
from pathlib import Path

LINT_SCRIPT = Path(__file__).resolve().parent / "lint_v2001.py"


def load_manifest(path: Path) -> tuple[dict, dict[str, dict]]:
    data = json.loads(path.read_text(encoding="utf-8-sig"))
    mods = {m["name"]: m for m in data.get("modules", [])}
    return data, mods


def resolve_deps(mod_names: list[str], mods: dict[str, dict]) -> list[str]:
    ordered: list[str] = []
    visiting: set[str] = set()
    visited: set[str] = set()

    def dfs(name: str) -> None:
        if name in visited:
            return
        if name in visiting:
            raise ValueError(f"Cyclic dependency detected at '{name}'")
        if name not in mods:
            raise KeyError(f"Module '{name}' not found in manifest")
        visiting.add(name)
        for dep in mods[name].get("deps", []):
            dfs(dep)
        visiting.remove(name)
        visited.add(name)
        ordered.append(name)

    for m in mod_names:
        dfs(m)
    return ordered


def strip_comments(txt: str) -> str:
    txt = re.sub(r"/\*.*?\*/", "", txt, flags=re.S)
    return re.sub(r"//.*", "", txt)


def cmd_validate(manifest_path: Path) -> int:
    data, mods = load_manifest(manifest_path)
    common_dir = manifest_path.parent
    disk_mods = sorted(p.stem for p in common_dir.glob("open_*.v"))

    errors: list[str] = []
    missing_in_manifest = [m for m in disk_mods if m not in mods]
    extra_in_manifest = [m for m in mods if m not in disk_mods]
    if missing_in_manifest:
        errors.append(f"Modules on disk missing from manifest: {missing_in_manifest}")
    if extra_in_manifest:
        errors.append(f"Modules in manifest missing on disk: {extra_in_manifest}")

    req_fields = ("name", "file", "domain", "reset_contract", "latency", "throughput", "param_matrix")
    for name, entry in sorted(mods.items()):
        for rf in req_fields:
            if rf not in entry:
                errors.append(f"{name}: missing required field '{rf}'")
        fp = common_dir / entry.get("file", f"{name}.v")
        if not fp.is_file():
            errors.append(f"{name}: file not found: {fp}")
            continue
        code = strip_comments(fp.read_text(encoding="utf-8", errors="ignore"))
        actual_deps = sorted(
            other for other in disk_mods if other != name and re.search(rf"\b{re.escape(other)}\b", code)
        )
        declared_deps = sorted(entry.get("deps", []))
        if actual_deps != declared_deps:
            errors.append(f"{name}: deps mismatch (declared={declared_deps}, detected={actual_deps})")

    if errors:
        for e in errors:
            print(f"[MANIFEST ERROR] {e}", file=sys.stderr)
        print(f"=== MANIFEST VALIDATION FAIL ({len(errors)} error(s)) ===", file=sys.stderr)
        return 1

    print(f"=== MANIFEST VALIDATION PASS ({len(mods)} primitives, schema & deps 100% consistent) ===")
    return 0


def cmd_filelist(manifest_path: Path, req_mods: list[str], out_path: str, rel_prefix: str) -> int:
    _, mods = load_manifest(manifest_path)
    common_dir = manifest_path.parent
    try:
        ordered = resolve_deps(req_mods, mods)
    except (KeyError, ValueError) as exc:
        print(f"[FILELIST ERROR] {exc}", file=sys.stderr)
        return 1

    lines: list[str] = []
    for name in ordered:
        fname = mods[name]["file"]
        if rel_prefix:
            lines.append(f"{rel_prefix.rstrip('/')}/{fname}")
        else:
            lines.append((common_dir / fname).resolve().as_posix())

    text = "\n".join(lines) + "\n"
    if out_path:
        op = Path(out_path)
        op.parent.mkdir(parents=True, exist_ok=True)
        op.write_text(text, encoding="utf-8")
        print(f"[FILELIST] Wrote {len(lines)} file(s) -> {op}")
    else:
        print(text, end="")
    return 0


def cmd_lint_matrix(manifest_path: Path, sel_mods: list[str], result_json: str, wsl_distro: str) -> int:
    _, mods = load_manifest(manifest_path)
    common_dir = manifest_path.parent
    targets = sel_mods if sel_mods else sorted(mods.keys())

    total = 0
    passed = 0
    failures: list[dict] = []

    for mod in targets:
        if mod not in mods:
            failures.append({"module": mod, "params": [], "error": "not found in manifest"})
            continue
        ordered = resolve_deps([mod], mods)
        rtl_files = [str((common_dir / mods[n]["file"]).resolve()) for n in ordered]
        matrix = mods[mod].get("param_matrix", [[]]) or [[]]
        for params in matrix:
            total += 1
            cmd = [sys.executable, str(LINT_SCRIPT), "--top", mod, "--rtl"] + rtl_files
            if params:
                cmd += ["--params"] + params
            if wsl_distro:
                cmd += ["--wsl-distro", wsl_distro]
            r = subprocess.run(cmd, capture_output=True, text=True, encoding="utf-8", errors="replace")
            if r.returncode == 0:
                passed += 1
            else:
                failures.append({"module": mod, "params": params, "error": (r.stdout + "\n" + r.stderr).strip()[:600]})

    res = {
        "tool": "manifest_tool.lint_matrix",
        "status": "PASS" if not failures else "FAIL",
        "exit_code": 0 if not failures else 1,
        "modules_checked": len(targets),
        "cases_total": total,
        "cases_passed": passed,
        "failures": failures,
    }
    if result_json:
        rp = Path(result_json)
        rp.parent.mkdir(parents=True, exist_ok=True)
        rp.write_text(json.dumps(res, indent=2) + "\n", encoding="utf-8")

    print(f"=== PARAMETER-MATRIX LINT: {passed}/{total} PASS across {len(targets)} module(s) ===")
    for f in failures:
        print(f"  [FAIL] {f['module']} {f['params']}:\n{f['error']}", file=sys.stderr)
    return 0 if not failures else 1


def main() -> None:
    ap = argparse.ArgumentParser(description="Common primitive manifest validator, filelist generator, and parameter-matrix linter.")
    sub = ap.add_subparsers(dest="cmd", required=True)

    p_val = sub.add_parser("validate", help="Validate manifest.json against rtl/common/*.v")
    p_val.add_argument("--manifest", required=True)

    p_fl = sub.add_parser("filelist", help="Generate dependency-ordered filelist.f")
    p_fl.add_argument("--manifest", required=True)
    p_fl.add_argument("--modules", nargs="+", required=True)
    p_fl.add_argument("--out", default="")
    p_fl.add_argument("--prefix", default="rtl/common", help="Relative prefix (empty for absolute paths)")

    p_lm = sub.add_parser("lint-matrix", help="Run parameter-matrix Dual-Lint")
    p_lm.add_argument("--manifest", required=True)
    p_lm.add_argument("--modules", nargs="*", default=[])
    p_lm.add_argument("--result-json", default="")
    p_lm.add_argument("--wsl-distro", default=os.environ.get("WSL_DISTRO", ""))

    args = ap.parse_args()
    mp = Path(args.manifest).resolve()
    if not mp.is_file():
        print(f"[MANIFEST ERROR] Not found: {mp}", file=sys.stderr)
        sys.exit(2)

    if args.cmd == "validate":
        sys.exit(cmd_validate(mp))
    elif args.cmd == "filelist":
        sys.exit(cmd_filelist(mp, args.modules, args.out, args.prefix))
    elif args.cmd == "lint-matrix":
        sys.exit(cmd_lint_matrix(mp, args.modules, args.result_json, args.wsl_distro))


if __name__ == "__main__":
    main()
