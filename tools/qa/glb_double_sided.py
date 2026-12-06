#!/usr/bin/env python3
"""Make a character .glb draw both sides of its cloth (capes, cloaks, banners).

Why: the Tripo models have one mesh and one material, and capes/cloaks are single-sided surfaces. With the default
back-face culling you see through them from the side that faces away from the surface (the front of a cape).
glTF's `doubleSided` flag turns culling off for a material; Godot imports it as cull_mode = disabled.

What it does: sets `doubleSided: true` on every material that has a base-colour texture (the body material). It
rewrites only the JSON chunk of the .glb; the binary data (mesh, skeleton, textures) is copied byte for byte.
Unlit materials (such as Itachi's void) and untextured patches are left alone.

Usage:  python -I tools/qa/glb_double_sided.py <file.glb> [<file.glb> ...] [--check]
        --check only reports; nothing is written.
Run it again after tools/glb_edit.py rebuilds a model, because the rebuild starts from the original.
"""
import json
import os
import struct
import sys

JSON_TYPE, BIN_TYPE = 0x4E4F534A, 0x004E4942


def patch(path: str, write: bool) -> str:
    with open(path, "rb") as fh:
        data = fh.read()
    magic, version, _total = struct.unpack_from("<4sII", data, 0)
    if magic != b"glTF" or version != 2:
        return "not a glb 2.0 file"
    pos = 12
    chunks = []
    while pos < len(data):
        length, ctype = struct.unpack_from("<II", data, pos)
        chunks.append((ctype, data[pos + 8:pos + 8 + length]))
        pos += 8 + length
    if not chunks or chunks[0][0] != JSON_TYPE:
        return "no JSON chunk first"
    doc = json.loads(chunks[0][1].decode("utf-8"))
    changed = []
    for i, m in enumerate(doc.get("materials", [])):
        textured = "baseColorTexture" in m.get("pbrMetallicRoughness", {})
        unlit = "KHR_materials_unlit" in m.get("extensions", {})
        if textured and not unlit and not m.get("doubleSided", False):
            m["doubleSided"] = True
            changed.append(i)
    if not changed:
        return "already double-sided (nothing to do)"
    if not write:
        return f"would set doubleSided on material(s) {changed}"
    js = json.dumps(doc, separators=(",", ":")).encode("utf-8")
    js += b" " * (-len(js) % 4)  # chunks are padded to 4 bytes (JSON with spaces)
    out = bytearray(struct.pack("<4sII", b"glTF", 2, 0))
    out += struct.pack("<II", len(js), JSON_TYPE) + js
    for ctype, body in chunks[1:]:
        out += struct.pack("<II", len(body), ctype) + body
    struct.pack_into("<I", out, 8, len(out))
    tmp = path + ".tmp"
    with open(tmp, "wb") as fh:
        fh.write(out)
    os.replace(tmp, path)
    return f"set doubleSided on material(s) {changed}"


if __name__ == "__main__":
    files = [a for a in sys.argv[1:] if not a.startswith("--")]
    check = "--check" in sys.argv
    for f in files:
        print(f"{f}: {patch(f, not check)}")
