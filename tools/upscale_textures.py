"""GPU texture upscaler for Lantern's character GLBs: writes an 8K copy (<name>_8k.glb) of a 4K model.

The original GLB is never modified. Each texture is treated by what it holds, because no one method suits all three:

    base colour   Real-ESRGAN x4plus on the GPU (realesrgan-ncnn-vulkan: Vulkan, so NVIDIA, AMD or Intel), then a
                  Lanczos step down to the target size. Going 4x and then down to 2x keeps edges clean and
                  averages away the model's own artefacts.
    normal map    Lanczos, then every texel renormalised to unit length. The AI model treats faint bumps as
                  noise and erases them (tested on Greythorn's armour), so normals never go through it.
    metal/rough   Lanczos. It is packed data (G = roughness, B = metallic, R and A unused), not a picture.

All three are stored as JPEG quality 95 with 4:4:4 chroma (no colour subsampling), so channels keep their own
detail. The 4K metal/rough maps are noisy PNGs of 25-30 MB that would grow to about 100 MB each at 8K, and
Godot re-compresses every texture for the GPU on import anyway.

Needs Python 3 with numpy and Pillow, plus realesrgan-ncnn-vulkan (github.com/xinntao/Real-ESRGAN, releases, v0.2.5.0:
realesrgan-ncnn-vulkan-20220424-windows.zip). Unzip it anywhere and point --esrgan at that folder.

    python -I tools/upscale_textures.py --esrgan <folder> assets/characters/greythorn/greythorn.glb [more.glb ...]

8K models are big (about 4x the texture memory of 4K): they are kept out of git (see .gitignore) and the
showcase uses them only when they exist. Rebuild them with this script.
"""
import argparse
import io
import json
import os
import shutil
import struct
import subprocess
import sys
import tempfile
import time

import numpy as np
from PIL import Image, ImageDraw

Image.MAX_IMAGE_PIXELS = None  # the 4x intermediate is 16384 px square

ROLE_PRIORITY = {"normal": 3, "data": 2, "color": 1}  # an image used two ways is handled the safest way


# ------------------------------------------------------------------------------------------------ GLB I/O

def long_path(p):
    """Windows refuses paths over 260 characters unless they carry the \\\\?\\ prefix; deep project folders hit it."""
    p = os.path.abspath(p)
    if os.name == "nt" and len(p) >= 240 and not p.startswith("\\\\?\\"):
        return "\\\\?\\" + p
    return p


def read_glb(path):
    b = open(long_path(path), "rb").read()
    magic, version, _ = struct.unpack_from("<4sII", b, 0)
    if magic != b"glTF" or version != 2:
        raise ValueError(f"{path} is not a glTF 2.0 binary")
    off = 12
    doc, bin_chunk = None, b""
    while off < len(b):
        length, kind = struct.unpack_from("<I4s", b, off)
        data = b[off + 8: off + 8 + length]
        if kind == b"JSON":
            doc = json.loads(data)
        elif kind == b"BIN\x00":
            bin_chunk = data
        off += 8 + length
    return doc, bin_chunk


def view_bytes(doc, bin_chunk, view_index):
    v = doc["bufferViews"][view_index]
    start = v.get("byteOffset", 0)
    return bin_chunk[start: start + v["byteLength"]]


def write_glb(path, doc, bin_chunk, replaced):
    """Writes doc + buffer, swapping the bytes of every bufferView in `replaced` ({view index: bytes})."""
    out = bytearray()
    for i, v in enumerate(doc["bufferViews"]):
        data = replaced[i] if i in replaced else view_bytes(doc, bin_chunk, i)
        out += b"\x00" * (-len(out) % 4)  # 4-byte alignment keeps accessor data valid
        v["byteOffset"] = len(out)
        v["byteLength"] = len(data)
        out += data
    out += b"\x00" * (-len(out) % 4)
    doc["buffers"][0]["byteLength"] = len(out)
    js = json.dumps(doc, separators=(",", ":")).encode()
    js += b" " * (-len(js) % 4)
    total = 12 + 8 + len(js) + 8 + len(out)
    with open(long_path(path), "wb") as f:
        f.write(struct.pack("<4sII", b"glTF", 2, total))
        f.write(struct.pack("<I4s", len(js), b"JSON") + js)
        f.write(struct.pack("<I4s", len(out), b"BIN\x00") + bytes(out))


def image_roles(doc):
    """image index -> 'color' | 'normal' | 'data', from how materials use each texture."""
    tex_src = [t.get("source") for t in doc.get("textures", [])]
    roles = {}

    def mark(info, role):
        if info and info.get("index") is not None:
            img = tex_src[info["index"]]
            if img is not None and ROLE_PRIORITY[role] > ROLE_PRIORITY.get(roles.get(img), 0):
                roles[img] = role

    for m in doc.get("materials", []):
        pb = m.get("pbrMetallicRoughness", {})
        mark(pb.get("baseColorTexture"), "color")
        mark(m.get("emissiveTexture"), "color")
        mark(pb.get("metallicRoughnessTexture"), "data")
        mark(m.get("occlusionTexture"), "data")
        mark(m.get("normalTexture"), "normal")
        for ext in m.get("extensions", {}).values():  # e.g. KHR_materials_specular maps: data
            for k, val in ext.items():
                if k.endswith("Texture") and isinstance(val, dict):
                    mark(val, "data")
    return roles


# ------------------------------------------------------------------------------------------------ upscaling

def esrgan(img, exe, models, gpu, work):
    """4x upscale of an RGB image on the GPU with Real-ESRGAN x4plus."""
    src = os.path.join(work, "in.png")
    dst = os.path.join(work, "out.png")
    img.convert("RGB").save(src, compress_level=1)
    if os.path.exists(dst):
        os.remove(dst)
    r = subprocess.run([exe, "-i", src, "-o", dst, "-n", "realesrgan-x4plus", "-m", models, "-s", "4",
                        "-g", str(gpu), "-f", "png"], cwd=work, capture_output=True, text=True)
    if r.returncode != 0 or not os.path.exists(dst):
        raise RuntimeError("realesrgan-ncnn-vulkan failed:\n" + (r.stderr or r.stdout)[-2000:])
    out = Image.open(dst)
    out.load()
    if out.size != (img.width * 4, img.height * 4):
        raise RuntimeError(f"unexpected upscale size {out.size}")
    return out.convert("RGB")


def renormalize(img):
    v = np.asarray(img, dtype=np.float32) / 127.5 - 1.0
    v[..., 2] = np.maximum(v[..., 2], 0.0)  # tangent-space normals always face out of the surface
    v /= np.linalg.norm(v, axis=2, keepdims=True) + 1e-6
    return Image.fromarray(np.clip((v + 1.0) * 127.5 + 0.5, 0, 255).astype(np.uint8))


def upscale(img, role, size, exe, models, gpu, work):
    img = img.convert("RGB")
    if role == "color":
        return esrgan(img, exe, models, gpu, work).resize((size, size), Image.LANCZOS)
    out = img.resize((size, size), Image.LANCZOS)
    return renormalize(out) if role == "normal" else out


def to_jpeg(img, quality):
    buf = io.BytesIO()
    img.save(buf, "JPEG", quality=quality, subsampling=0, optimize=True)
    return buf.getvalue()


def most_detailed_box(img, box=384):
    g = np.asarray(img.convert("L").resize((img.width // 8, img.height // 8)), dtype=np.float32)
    hp = np.abs(np.diff(g, axis=0))[:, :-1] + np.abs(np.diff(g, axis=1))[:-1, :]
    k = box // 8
    best, at = -1.0, (0, 0)
    for y in range(0, hp.shape[0] - k, k // 2):
        for x in range(0, hp.shape[1] - k, k // 2):
            s = float(hp[y:y + k, x:x + k].mean())
            if s > best:
                best, at = s, (x * 8, y * 8)
    return at[0], at[1], at[0] + box, at[1] + box


def preview(before, after, scale, path):
    """Before/after crop of the base colour's most detailed area, at the new size, for checking by eye."""
    x0, y0, x1, y1 = most_detailed_box(before)
    a = before.crop((x0, y0, x1, y1)).resize(((x1 - x0) * scale, (y1 - y0) * scale), Image.LANCZOS)
    b = after.crop((x0 * scale, y0 * scale, x1 * scale, y1 * scale))
    w, h = a.size
    sheet = Image.new("RGB", (w * 2 + 12, h + 30), (18, 14, 12))
    sheet.paste(a, (0, 30))
    sheet.paste(b, (w + 12, 30))
    ImageDraw.Draw(sheet).text((8, 8), "before: original, resized   |   after: GPU upscale", fill=(235, 215, 175))
    sheet.save(long_path(path), quality=90)


# ------------------------------------------------------------------------------------------------ Godot

# Godot extracts a GLB's embedded images beside it as "<glb name>_<image name>" and imports them Lossless
# (uncompressed on the GPU) until the editor sees them used in 3D. Uncompressed 8K is ~340 MB per texture with
# mipmaps, so the import settings are written up front: BC7 for colour and data, BC5 for normals (Godot
# rebuilds Z in the shader), about a quarter of the memory.
GODOT_PARAMS = {
    "color": {"compress/mode": 2, "compress/high_quality": "true", "compress/normal_map": 2},
    "data": {"compress/mode": 2, "compress/high_quality": "true", "compress/normal_map": 2},
    "normal": {"compress/mode": 2, "compress/high_quality": "false", "compress/normal_map": 1},
}


def extract_for_godot(glb_path, doc, roles, image_bytes):
    """Writes each texture beside the GLB as Godot's importer would extract it, plus its import settings.

    Godot skips extracting an image whose .import file already exists (it assumes it did so before), so the
    image and its settings go down together. Godot imports textures before scenes, so the GLB then links the
    compressed textures instead of embedding the raw images.
    """
    stem = os.path.splitext(os.path.basename(glb_path))[0]
    folder = os.path.dirname(os.path.abspath(glb_path))
    for i, data in image_bytes.items():
        im = doc["images"][i]
        ext = ".jpg" if im.get("mimeType") == "image/jpeg" else ".png"
        img_path = os.path.join(folder, f"{stem}_{os.path.splitext(im.get('name', f'image_{i}'))[0]}{ext}")
        with open(long_path(img_path), "wb") as f:
            f.write(data)
        settings = long_path(img_path + ".import")
        if os.path.exists(settings):
            continue  # already set up (by Godot or by hand): keep those settings
        params = {**GODOT_PARAMS[roles[i]], "mipmaps/generate": "true", "detect_3d/compress_to": 0}
        with open(settings, "w", newline="\n") as f:
            f.write('[remap]\n\nimporter="texture"\ntype="CompressedTexture2D"\n\n[params]\n\n')
            f.write("".join(f"{k}={v}\n" for k, v in params.items()))


# ------------------------------------------------------------------------------------------------ main

def process(path, args, exe, models):
    doc, bin_chunk = read_glb(path)
    roles = image_roles(doc)
    stem, _ = os.path.splitext(path)
    replaced = {}
    before_after = None
    work = tempfile.mkdtemp(prefix="lantern_upscale_")
    try:
        for i, im in enumerate(doc.get("images", [])):
            if "bufferView" not in im or i not in roles:
                continue
            src = Image.open(io.BytesIO(view_bytes(doc, bin_chunk, im["bufferView"])))
            src.load()
            size = max(src.size) * args.scale
            if src.width != src.height:
                print(f"  skip image {i} ({src.size}): not square")
                continue
            t0 = time.time()
            out = upscale(src, roles[i], size, exe, models, args.gpu, work)
            replaced[im["bufferView"]] = to_jpeg(out, args.quality)
            name = im.get("name", f"image_{i}")
            im["name"] = os.path.splitext(name)[0] + ".jpg"
            im["mimeType"] = "image/jpeg"
            print(f"  {name}: {roles[i]} {src.width} -> {size} px in {time.time() - t0:.0f} s "
                  f"({len(replaced[im['bufferView']]) / 1e6:.1f} MB)")
            if roles[i] == "color" and before_after is None:
                before_after = (src.convert("RGB"), out)
        if not replaced:
            print("  nothing to upscale")
            return None
        k = (max(Image.open(io.BytesIO(r)).size) for r in replaced.values())
        out_path = f"{stem}_{max(k) // 1024}k.glb"
        doc.setdefault("asset", {}).setdefault("extras", {})["lantern_upscale"] = {
            "source": os.path.basename(path), "scale": args.scale,
            "color": "Real-ESRGAN x4plus (realesrgan-ncnn-vulkan) then Lanczos",
            "normal": "Lanczos + renormalise", "data": "Lanczos"}
        write_glb(out_path, doc, bin_chunk, replaced)
        images = doc.get("images", [])
        extract_for_godot(out_path, doc, roles, {i: replaced[im["bufferView"]] for i, im in enumerate(images)
                                                 if im.get("bufferView") in replaced})
        if before_after:
            preview(before_after[0], before_after[1], args.scale, out_path + ".preview.jpg")
        print(f"  wrote {out_path} ({os.path.getsize(out_path) / 1e6:.0f} MB)")
        return out_path
    finally:
        shutil.rmtree(work, ignore_errors=True)


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("glb", nargs="+")
    ap.add_argument("--esrgan", default=os.environ.get("LANTERN_ESRGAN"),
                    help="folder with realesrgan-ncnn-vulkan(.exe) and its models/ folder")
    ap.add_argument("--scale", type=int, default=2, help="output size = source size x this (2: 4K -> 8K)")
    ap.add_argument("--gpu", type=int, default=0, help="Vulkan GPU index (the tool prints the list)")
    ap.add_argument("--quality", type=int, default=95, help="JPEG quality of the new textures")
    args = ap.parse_args()
    if not args.esrgan:
        sys.exit("Give --esrgan <folder> (or set LANTERN_ESRGAN). See the notes at the top of this file.")
    exe = os.path.join(args.esrgan, "realesrgan-ncnn-vulkan.exe" if os.name == "nt" else "realesrgan-ncnn-vulkan")
    models = os.path.join(args.esrgan, "models")
    if not os.path.isfile(exe) or not os.path.isfile(os.path.join(models, "realesrgan-x4plus.param")):
        sys.exit(f"realesrgan-ncnn-vulkan or its realesrgan-x4plus model was not found in {args.esrgan}")
    for p in args.glb:
        print(p)
        process(p, args, exe, models)


if __name__ == "__main__":
    main()
