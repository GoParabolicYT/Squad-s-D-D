"""Build docs/data/code_map.json: every GDScript class, scene, autoload and test in Lantern, in one small file.

Helpers and future sessions read this instead of opening dozens of scripts to learn the API. It is generated,
so it never drifts from the code: run it after every phase (the phase gate does).

    python tools/dev/build_code_map.py            (writes docs/data/code_map.json)
    python tools/dev/build_code_map.py --check    (exit 1 if the file is out of date)

Only the public surface is listed: class_name, extends, signals, constants, exported/public vars and public
functions (names not starting with "_"), with their typed signatures and the first line of their ## doc comment.
campaign/ (private), .godot/ and the Mixamo cache are never scanned.
"""
from __future__ import annotations

import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
OUT = ROOT / "docs" / "data" / "code_map.json"
SKIP = {".godot", ".git", "mixamo_local", "__pycache__", "renders", "previews"}

RX_CLASS = re.compile(r"^class_name\s+(\w+)")
RX_EXTENDS = re.compile(r"^extends\s+(.+)$")
RX_SIGNAL = re.compile(r"^signal\s+(\w+)\s*(\(.*\))?")
RX_CONST = re.compile(r"^const\s+([A-Z_][A-Z0-9_]*)\b")
RX_VAR = re.compile(r"^(?:@export\S*\s+)?var\s+([a-z]\w*)\s*(:\s*[^=]+)?")
RX_FUNC = re.compile(r"^(static\s+)?func\s+([a-z]\w*)\s*(\(.*?\))\s*(->\s*[^:]+)?:")
RX_ENUM = re.compile(r"^enum\s+(\w+)")


def walk(ext: str):
    for p in sorted(ROOT.rglob(f"*{ext}")):
        rel = p.relative_to(ROOT)
        # Skip only the top-level campaign/ (story files); core/campaign/ is engine code.
        if rel.parts[0] == "campaign" or any(part in SKIP for part in rel.parts):
            continue
        yield p, rel.as_posix()


def doc_above(lines: list[str], i: int) -> str:
    """First line of the ## comment block right above line i."""
    j = i - 1
    block: list[str] = []
    while j >= 0 and lines[j].lstrip().startswith("##"):
        block.insert(0, lines[j].lstrip()[2:].strip())
        j -= 1
    return block[0] if block else ""


def scan_script(path: Path) -> dict:
    lines = path.read_text(encoding="utf-8", errors="replace").splitlines()
    info: dict = {"signals": [], "consts": [], "enums": [], "vars": [], "funcs": []}
    header_doc: list[str] = []
    for i, raw in enumerate(lines):
        line = raw.rstrip()
        if line.startswith((" ", "\t")):
            continue  # only top-level declarations
        if m := RX_CLASS.match(line):
            info["class_name"] = m.group(1)
        elif m := RX_EXTENDS.match(line):
            info["extends"] = m.group(1).strip().strip('"')
        elif m := RX_SIGNAL.match(line):
            info["signals"].append(m.group(1) + (m.group(2) or ""))
        elif m := RX_CONST.match(line):
            info["consts"].append(m.group(1))
        elif m := RX_ENUM.match(line):
            info["enums"].append(m.group(1))
        elif m := RX_VAR.match(line):
            t = (m.group(2) or "").lstrip(":").strip()
            info["vars"].append(f"{m.group(1)}: {t}" if t else m.group(1))
        elif m := RX_FUNC.match(line):
            sig = f"{'static ' if m.group(1) else ''}{m.group(2)}{m.group(3)}{(' ' + m.group(4)) if m.group(4) else ''}"
            entry = {"sig": sig.replace("  ", " ")}
            d = doc_above(lines, i)
            if d:
                entry["doc"] = d
            info["funcs"].append(entry)
    # the class doc: ## lines right after class_name/extends
    for raw in lines[:40]:
        s = raw.strip()
        if s.startswith("##"):
            header_doc.append(s[2:].strip())
        elif header_doc and not s.startswith("##"):
            break
    if header_doc:
        info["doc"] = " ".join(header_doc)[:300]
    return {k: v for k, v in info.items() if v}


def autoloads() -> dict:
    out: dict = {}
    text = (ROOT / "project.godot").read_text(encoding="utf-8")
    sect = re.search(r"\[autoload\](.*?)(\n\[|\Z)", text, re.S)
    if sect:
        for m in re.finditer(r'^(\w+)="\*?(res://[^"]+)"', sect.group(1), re.M):
            out[m.group(1)] = m.group(2)
    return out


def scenes() -> dict:
    out: dict = {}
    for p, rel in walk(".tscn"):
        text = p.read_text(encoding="utf-8", errors="replace")
        m = re.search(r'\[ext_resource[^\]]*type="Script"[^\]]*path="(res://[^"]+)"', text)
        root = re.search(r'\[node name="([^"]+)" type="([^"]+)"', text)
        out[rel] = {"root": f"{root.group(1)} ({root.group(2)})" if root else "", "script": m.group(1) if m else ""}
    return out


def build() -> dict:
    scripts: dict = {}
    tests: dict = {}
    for p, rel in walk(".gd"):
        info = scan_script(p)
        if rel.startswith("tests/unit/"):
            tests[rel] = sum(1 for f in info.get("funcs", []) if f["sig"].startswith("test_"))
            continue
        scripts[rel] = info
    classes = {v["class_name"]: k for k, v in scripts.items() if "class_name" in v}
    main = re.search(r'run/main_scene="([^"]+)"', (ROOT / "project.godot").read_text(encoding="utf-8"))
    return {
        "about": "Generated by tools/dev/build_code_map.py. Public surface of every script; do not edit by hand.",
        "main_scene": main.group(1) if main else "",
        "autoloads": autoloads(),
        "classes": dict(sorted(classes.items())),
        "scripts": scripts,
        "scenes": scenes(),
        "tests": {"files": tests, "total_test_functions": sum(tests.values())},
    }


def main() -> int:
    data = build()
    text = json.dumps(data, indent=1, ensure_ascii=False) + "\n"
    if "--check" in sys.argv:
        current = OUT.read_text(encoding="utf-8") if OUT.exists() else ""
        if current != text:
            print("docs/data/code_map.json is out of date: run tools/dev/build_code_map.py")
            return 1
        print("code map up to date")
        return 0
    OUT.parent.mkdir(parents=True, exist_ok=True)
    OUT.write_text(text, encoding="utf-8", newline="\n")
    print(f"wrote {OUT.relative_to(ROOT).as_posix()}: {len(data['classes'])} classes, "
          f"{len(data['scripts'])} scripts, {len(data['scenes'])} scenes, "
          f"{data['tests']['total_test_functions']} tests")
    return 0


if __name__ == "__main__":
    sys.exit(main())
