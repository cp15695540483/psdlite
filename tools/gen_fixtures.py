#!/usr/bin/env python3
"""Generate deterministic PSD/PSB fixtures and expected.json.

Only the Python standard library is used. Run from anywhere:

    python tools/gen_fixtures.py
"""

import hashlib
import json
import os
import struct
import sys

sys.stdout.reconfigure(encoding="utf-8")

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
TESTDATA = os.path.join(ROOT, "testdata")


def be(fmt, *values):
    return struct.pack(">" + fmt, *values)


def pascal(name, align):
    raw = name.encode("ascii")
    data = bytes([len(raw)]) + raw
    pad = (align - len(data) % align) % align
    return data + b"\x00" * pad


def u16(v):
    return be("H", v)


def i16(v):
    return be("h", v)


def u32(v):
    return be("I", v)


def i32(v):
    return be("i", v)


def i64(v):
    return be("q", v)


def u64(v):
    return be("Q", v)


def packbits(row):
    out = bytearray()
    i = 0
    n = len(row)
    while i < n:
        run = 1
        while i + run < n and row[i + run] == row[i] and run < 128:
            run += 1
        if run >= 2:
            out += bytes([257 - run, row[i]])
            i += run
            continue
        lit = 1
        while i + lit < n and lit < 128:
            nxt = i + lit
            if nxt + 1 < n and row[nxt] == row[nxt + 1]:
                break
            lit += 1
        out += bytes([lit - 1]) + bytes(row[i : i + lit])
        i += lit
    return bytes(out)


def predicted(flat, width):
    """Horizontal delta per row (TIFF Predictor 2), as PSD compression 3 stores it."""
    out = bytearray()
    for start in range(0, len(flat), width):
        previous = 0
        for value in flat[start:start + width]:
            out.append((value - previous) & 0xFF)
            previous = value
    return bytes(out)


def predicted16(flat, width):
    """Horizontal delta over big-endian 16-bit samples."""
    out = bytearray()
    for start in range(0, len(flat), width * 2):
        previous = 0
        for i in range(start, start + width * 2, 2):
            value = (flat[i] << 8) | flat[i + 1]
            out += be("H", (value - previous) & 0xFFFF)
            previous = value
    return bytes(out)


def sample_bytes(values, depth):
    if depth == 16:
        return b"".join(be("H", v) for v in values)
    return bytes(values)


def _adler32(data):
    a, b = 1, 0
    for byte in data:
        a = (a + byte) % 65521
        b = (b + a) % 65521
    return (b << 16) | a


def deflate_stored(data):
    """Deterministic zlib stream built from stored deflate blocks.

    Python zlib.compress depends on the linked zlib build, which made the
    fixtures differ between Windows and the CI runner. Stored blocks are
    byte-identical everywhere; fixed/dynamic Huffman decode is covered by
    src/inflate_wbtest.mbt instead.
    """
    out = bytearray()
    out += b"\x78\x01"
    n = len(data)
    pos = 0
    while True:
        chunk = data[pos:pos + 65535]
        pos += len(chunk)
        final = 1 if pos >= n else 0
        out.append(final)
        ln = len(chunk)
        out += struct.pack("<H", ln)
        out += struct.pack("<H", ln ^ 0xFFFF)
        out += chunk
        if pos >= n:
            break
    out += struct.pack(">I", _adler32(data))
    return bytes(out)

def channel_payload(rows, compression, version, depth=8):
    flat = b"".join(sample_bytes(r, depth) for r in rows)
    if compression == 0:
        return u16(0) + flat
    if compression == 2:

        return u16(2) + deflate_stored(flat)
    if compression == 3:

        payload = predicted16(flat, len(rows[0])) if depth == 16 else (
            predicted(flat, len(rows[0])))
        return u16(3) + deflate_stored(payload)
    counts = [packbits(sample_bytes(r, depth)) for r in rows]
    width = 2 if version == 1 else 4
    header = b"".join(be("H" if width == 2 else "I", len(r)) for r in counts)
    return u16(1) + header + b"".join(counts)


def channel_value(px, index):
    """A pixel is either a per-channel tuple or a single scalar sample."""
    if isinstance(px, (tuple, list)):
        return px[index]
    return px


def make_layer(name, rect, rgba, blend="norm", opacity=255, visible=True,
               clipping=0, layer_id=0, section=0, compression=0,
               channel_ids=None, luni=None, mask=None, depth=8,
               extra_blocks=None):
    """rgba: rows of channel tuples, or rows of scalar samples for one channel."""
    if channel_ids is None:
        channel_ids = [0, 1, 2]
    return {
        "name": name,
        "luni": luni,
        "rect": rect,
        "rgba": rgba,
        "blend": blend,
        "opacity": opacity,
        "visible": visible,
        "clipping": clipping,
        "id": layer_id,
        "section": section,
        "compression": compression,
        "channel_ids": channel_ids,
        "mask": mask,
        "extra_blocks": extra_blocks or [],
        "depth": depth,
    }


def layer_record(layer, version):
    top, left, bottom, right = layer["rect"]
    rows_by_channel = {}
    channel_ids = list(layer["channel_ids"])
    mask = layer.get("mask")
    if mask is not None:
        channel_ids = [-2] + channel_ids
    if layer["rgba"]:
        for cid in channel_ids:
            if cid == -2:
                rows = mask["rows"]
                compression = mask.get("compression", 0)
            elif cid == -1:
                rows = [[px[3] for px in row] for row in layer["rgba"]]
                compression = layer["compression"]
            else:
                idx = cid if cid >= 0 else 0
                rows = [[channel_value(px, idx) for px in row]
                        for row in layer["rgba"]]
                compression = layer["compression"]
            rows_by_channel[cid] = channel_payload(
                rows, compression, version, layer.get("depth", 8))
    rec = ((i64(top) + i64(left) + i64(bottom) + i64(right))
           if version == 2 else
           (i32(top) + i32(left) + i32(bottom) + i32(right)))
    rec += u16(len(rows_by_channel))
    for cid, payload in rows_by_channel.items():
        rec += i16(cid) + (u32(len(payload)) if version == 1 else u64(len(payload)))
    key = layer["blend"].ljust(4)
    rec += b"8BIM" + key.encode("ascii")
    flags = 0 if layer["visible"] else 0x02
    rec += bytes([layer["opacity"], layer["clipping"], flags, 0])
    if mask is not None:
        mt, ml, mb, mr = mask["rect"]
        body = (i32(mt) + i32(ml) + i32(mb) + i32(mr)
                + bytes([mask.get("background", 0), mask.get("flags", 0)])
                + b"\x00\x00")
        extra = u32(len(body)) + body
    else:
        extra = u32(0)
    extra += u32(0)  # blending ranges
    extra += pascal(layer["name"], 4)
    if layer["luni"] is not None:
        text = layer["luni"].encode("utf-16-be")
        extra += b"8BIM" + b"luni" + u32(len(text) + 4) + u32(len(text) // 2) + text
    if layer["section"] != 0:
        extra += b"8BIM" + b"lsct" + u32(4) + u32(layer["section"])
    if layer["id"]:
        if version == 2 and layer.get("b64"):
            extra += b"8B64" + b"lyid" + u32(4) + u32(layer["id"])
        else:
            extra += b"8BIM" + b"lyid" + u32(4) + u32(layer["id"])
    for blk_key, blk_payload in layer.get("extra_blocks", []):
        extra += (b"8BIM" + blk_key.encode("ascii") + u32(len(blk_payload))
                  + blk_payload)
    rec += u32(len(extra)) + extra
    return rec, list(rows_by_channel.values())


def layer_and_mask(records, version):
    merged_alpha = any(r.get("merged_alpha") for r in records)
    count = -len(records) if merged_alpha else len(records)
    body = i16(count)
    payloads = []
    for rec in records:
        record_bytes, channels = layer_record(rec, version)
        body += record_bytes
        payloads.extend(channels)
    for payload in payloads:
        body += payload
    if version == 1:
        return u32(len(body) + 8) + u32(len(body)) + body + u32(0)
    return u64(len(body) + 12) + u64(len(body)) + body + u32(0)


def image_resources(entries):
    body = b""
    for rid, name, data in entries:
        if len(data) % 2:
            data += b"\x00"
        body += b"8BIM" + u16(rid) + pascal(name, 2) + u32(len(data)) + data
    return u32(len(body)) + body


# Fixed sRGB-like ICC payload. Embedded so the fixtures do not depend on
# whether Pillow/lcms happens to be installed on the machine that generates them.
_SRGB_DESC = b"sRGB"


def srgb_profile_bytes():
    """No ICC payload.

    The fixture set must be byte-identical on every machine. Generating an sRGB
    profile through Pillow/lcms makes the sample depend on whether Pillow is
    installed, and a hand-rolled profile is not parseable by psd-tools, so the
    sample carries no ICC resource at all.
    """
    return b""


def resolution_info(dpi=72):
    fixed = int(dpi * 65536)
    return be("I", fixed) + u16(1) + u16(1) + be("I", fixed) + u16(1) + u16(1)
def build_psd(filename, version, width, height, color_mode, records,
              resources, merged_rows, palette=b"", channels=3,
              merged_compression=0, depth=8):
    header = b"8BPS" + u16(version) + b"\x00" * 6 + u16(channels)
    header += (u32(height) + u32(width)) if version == 1 else (
        u64(height) + u64(width)
    )
    header += u16(depth) + u16(color_mode)
    color = u32(len(palette)) + palette
    data = header + color + image_resources(resources)
    data += layer_and_mask(records, version) if records else (
        u32(0) if version == 1 else u64(0)
    )
    flat = bytearray()
    for c in range(channels):
        for row in merged_rows:
            for px in row:
                value = channel_value(px, c)
                if depth == 16:
                    flat += be("H", value)
                else:
                    flat.append(value)
    if merged_compression == 0:
        data += u16(0) + bytes(flat)
    else:

        payload = bytes(flat)
        if merged_compression == 3:
            payload = (predicted16(payload, width) if depth == 16 else
                       predicted(payload, width))
        data += u16(merged_compression) + deflate_stored(payload)
    path = os.path.join(TESTDATA, filename)
    with open(path, "wb") as fp:
        fp.write(data)
    return path


# --- reference compositor (mirrors F8 exactly) -------------------------------

BLEND_KEYS = {
    "norm", "mul ", "scrn", "over", "dark", "lite", "diff", "lddg",
    "idiv", "lbrn", "dkCl", "div ", "lgCl", "sLit", "hLit", "vLit",
    "lLit", "pLit", "hMix", "smud", "fsub", "fdiv",
}


def _blend(key, cb, cs):
    if key == "mul ":
        return cb * cs
    if key == "scrn":
        return cb + cs - cb * cs
    if key == "over":
        return 2 * cb * cs if cb <= 0.5 else 1 - 2 * (1 - cb) * (1 - cs)
    if key == "dark":
        return min(cb, cs)
    if key == "lite":
        return max(cb, cs)
    if key == "diff":
        return abs(cb - cs)
    if key == "lddg":
        return min(1.0, cb + cs)
    if key == "idiv":
        return 0.0 if cs <= 0 else 1 - min(1.0, (1 - cb) / cs)
    if key == "lbrn":
        return max(0.0, cb + cs - 1)
    if key == "div ":
        return 1.0 if cs >= 1 else min(1.0, cb / (1 - cs))
    if key == "dkCl":
        return min(cb, cs)
    if key == "lgCl":
        return max(cb, cs)
    if key == "hLit":
        return 2 * cb * cs if cs < 0.5 else 1 - 2 * (1 - cb) * (1 - cs)
    if key == "sLit":
        if cs < 0.5:
            return cb - (1 - 2 * cs) * cb * (1 - cb)
        return cb + (2 * cs - 1) * (cb ** 0.5 - cb)
    if key == "vLit":
        if cs < 0.5:
            return 0.0 if cs <= 0 else 1 - min(1.0, (1 - cb) / (2 * cs))
        return 1.0 if cs >= 1 else min(1.0, cb / (2 - 2 * cs))
    if key == "lLit":
        if cs < 0.5:
            return max(0.0, cb + 2 * cs - 1)
        return min(1.0, cb + 2 * cs - 1)
    if key == "pLit":
        if cs < 0.5:
            return cb if cb < 2 * cs else 2 * cs
        return cb if cb > 2 * cs - 1 else 2 * cs - 1
    if key == "hMix":
        return 0.0 if cb <= 1 - cs else 1.0
    if key == "smud":
        return cb + cs - 2 * cb * cs
    if key == "fsub":
        return max(0.0, cb - cs)
    if key == "fdiv":
        return 0.0 if cs <= 0 else min(1.0, cb / cs)
    return cs


def _round8(v):
    return max(0, min(255, int(v * 255.0)))  # truncate like psd-tools float32 -> uint8


def composite(layers, width, height, background=(0, 0, 0, 0),
              respect_visibility=True):
    canvas = [[background for _ in range(width)] for _ in range(height)]
    for layer in layers:
        if not layer["rgba"] or (respect_visibility and not layer["visible"]):
            continue
        key = layer["blend"] if layer["blend"] in BLEND_KEYS else "norm"
        top, left, bottom, right = layer["rect"]
        opacity = layer["opacity"]
        mask = layer.get("mask")
        for y in range(bottom - top):
            cy = top + y
            if not (0 <= cy < height):
                continue
            for x in range(right - left):
                cx = left + x
                if not (0 <= cx < width):
                    continue
                sr, sg, sb, sa = layer.get("rgba8", layer["rgba"])[y][x]
                mask_value = 255
                if mask is not None and not (mask.get("flags", 0) & 0x02):
                    mt, ml, mb, mr = mask["rect"]
                    mx, my = cx - ml, cy - mt
                    if 0 <= mx < mr - ml and 0 <= my < mb - mt:
                        mask_value = mask["rows"][my][mx]
                    else:
                        mask_value = mask.get("background", 0)
                    if mask.get("flags", 0) & 0x04:
                        mask_value = 255 - mask_value
                dr, dg, db, da = canvas[cy][cx]
                s = sa / 255.0 * (opacity / 255.0) * (mask_value / 255.0)
                if s <= 0.0:
                    continue
                d = da / 255.0
                ao = s + d * (1 - s)
                out = []
                for cd, cs in ((dr / 255.0, sr / 255.0), (dg / 255.0, sg / 255.0),
                               (db / 255.0, sb / 255.0)):
                    b = _blend(key, cd, cs)
                    cs2 = (1 - d) * cs + d * b
                    out.append(0.0 if ao == 0 else (s * cs2 + (1 - s) * d * cd) / ao)
                canvas[cy][cx] = tuple(_round8(v) for v in out) + (_round8(ao),)
    return canvas


def rgba_sha256(canvas):
    flat = bytearray()
    for row in canvas:
        for px in row:
            flat.extend(px)
    return hashlib.sha256(bytes(flat)).hexdigest()


def rows_from(fn, w, h):
    return [[fn(x, y) for x in range(w)] for y in range(h)]


def channels_sha(rgba):
    out = {}
    for cid in (0, 1, 2):
        flat = bytearray()
        for row in rgba:
            for px in row:
                flat.append(px[cid])
        out[str(cid)] = hashlib.sha256(bytes(flat)).hexdigest()
    return out


# --- fixtures ---------------------------------------------------------------

def fixture_rgb8():
    w, h = 64, 48

    def color(x, y):
        return ((3 * x + y) % 256, (x + 2 * y) % 256, (5 * x + 3 * y) % 256, 255)

    rgba = rows_from(color, w, h)
    layer = make_layer("Background", (0, 0, h, w), rgba, layer_id=1)
    layer["merged_alpha"] = False
    canvas = composite([layer], w, h)
    resources = [
        (1005, "ResolutionInfo", resolution_info(72)),
        (1006, "Alpha channel names", pascal("Alpha 1", 2)),
    ]
    icc = srgb_profile_bytes()
    if icc:
        resources.append((1039, "ICC profile", icc))
    build_psd("rgb8.psd", 1, w, h, 3, [layer], resources, canvas)
    return {
        "width": w, "height": h, "depth": 8, "version": 1,
        "color_mode": "RGB", "channels": 3,
        "layers": [{"name": "Background", "depth": 0, "id": 1,
                    "rect": {"top": 0, "left": 0, "bottom": h, "right": w},
                    "opacity": 255, "visible": True, "blend_key": "norm",
                    "clipping": 0}],
        "composite_sha256": rgba_sha256(canvas),
        "channel_sha256": {"0": channels_sha(rgba)},
        "pixel_samples": [[0, 0, "%02x%02x%02x%02x" % canvas[0][0]],
                          [w - 1, h - 1, "%02x%02x%02x%02x" % canvas[h - 1][w - 1]]],
    }


def fixture_rle8():
    w, h = 64, 48
    base = rows_from(lambda x, y: (200, 100, 50, 255), w, h)
    tint = rows_from(lambda x, y: (10, 240, 120, 200), 32, 32)
    l1 = make_layer("Base", (0, 0, h, w), base, layer_id=1)
    l2 = make_layer("Tint", (8, 16, 40, 48), tint, blend="norm", opacity=200,
                    layer_id=2, compression=1, channel_ids=[0, 1, 2, -1])
    canvas = composite([l1, l2], w, h)
    build_psd("rle8.psd", 1, w, h, 3, [l1, l2], [], canvas)
    return {
        "width": w, "height": h, "depth": 8, "version": 1,
        "color_mode": "RGB", "channels": 3,
        "layers": [
            {"name": "Base", "depth": 0, "id": 1,
             "rect": {"top": 0, "left": 0, "bottom": h, "right": w},
             "opacity": 255, "visible": True, "blend_key": "norm", "clipping": 0},
            {"name": "Tint", "depth": 0, "id": 2,
             "rect": {"top": 8, "left": 16, "bottom": 40, "right": 48},
             "opacity": 200, "visible": True, "blend_key": "norm", "clipping": 0},
        ],
        "composite_sha256": rgba_sha256(canvas),
        "channel_sha256": {"0": channels_sha(base), "1": channels_sha(tint)},
        "pixel_samples": [[0, 0, "%02x%02x%02x%02x" % canvas[0][0]],
                          [20, 20, "%02x%02x%02x%02x" % canvas[20][20]]],
    }


def fixture_layers3():
    w, h = 32, 32
    base = rows_from(lambda x, y: ((x * 4) % 256, (y * 4) % 256, 90, 255), w, h)
    inner = rows_from(lambda x, y: (250, 40, 160, 255), 16, 16)
    base_layer = make_layer("Base", (0, 0, h, w), base, blend="diss", layer_id=1)
    base_layer["merged_alpha"] = True
    group = make_layer("GRP", (0, 0, 0, 0), [], blend="pass", layer_id=2,
                       section=3, luni="Group A")
    child = make_layer("Inner", (8, 8, 24, 24), inner, opacity=128, visible=False,
                       layer_id=3)
    divider = make_layer("Group A", (0, 0, 0, 0), [], blend="pass",
                         layer_id=0, section=1)
    canvas = composite([base_layer, group, child], w, h)
    build_psd("layers3.psd", 1, w, h, 3, [base_layer, group, child, divider],
              [(1005, "ResolutionInfo", resolution_info(72))], canvas)
    return {
        "width": w, "height": h, "depth": 8, "version": 1,
        "color_mode": "RGB", "channels": 3,
        "layers": [
            {"name": "Base", "depth": 0, "id": 1,
             "rect": {"top": 0, "left": 0, "bottom": h, "right": w},
             "opacity": 255, "visible": True, "blend_key": "diss", "clipping": 0},
            {"name": "Group A", "depth": 0, "id": 2,
             "rect": {"top": 0, "left": 0, "bottom": 0, "right": 0},
             "opacity": 255, "visible": True, "blend_key": "pass", "clipping": 0},
            {"name": "Inner", "depth": 1, "id": 3,
             "rect": {"top": 8, "left": 8, "bottom": 24, "right": 24},
             "opacity": 128, "visible": False, "blend_key": "norm", "clipping": 0},
        ],
        "has_merged_alpha": True,
        "composite_sha256": rgba_sha256(canvas),
        "warnings_expected": ["unsupported blend key 'diss' -> norm"],
    }


def fixture_blend():
    w, h = 16, 16
    base = rows_from(lambda x, y: (200, 100, 50, 255), w, h)
    l0 = make_layer("Base", (0, 0, h, w), base, layer_id=1)
    specs = [("Multiply", (0, 0, 8, 8), "mul "), ("Screen", (0, 8, 8, 16), "scrn"),
             ("Overlay", (8, 0, 16, 8), "over"), ("Lighten", (8, 8, 16, 16), "lite")]
    layers = [l0]
    for i, (name, rect, key) in enumerate(specs):
        rw, rh = rect[3] - rect[1], rect[2] - rect[0]
        px = rows_from(lambda x, y: (90, 210, 150, 255), rw, rh)
        layers.append(make_layer(name, rect, px, blend=key, layer_id=i + 2,
                                 channel_ids=[0, 1, 2, -1]))
    canvas = composite(layers, w, h)
    build_psd("blend.psd", 1, w, h, 3, layers, [], canvas)
    return {
        "width": w, "height": h, "depth": 8, "version": 1,
        "color_mode": "RGB", "channels": 3,
        "layers": [{"name": x["name"], "depth": 0, "id": x["id"],
                    "rect": {"top": x["rect"][0], "left": x["rect"][1],
                             "bottom": x["rect"][2], "right": x["rect"][3]},
                    "opacity": x["opacity"], "visible": x["visible"],
                    "blend_key": x["blend"], "clipping": x["clipping"]}
                   for x in layers],
        "composite_sha256": rgba_sha256(canvas),
        "pixel_samples": [[2, 2, "%02x%02x%02x%02x" % canvas[2][2]]],
    }


def fixture_psb8():
    w, h = 8, 8
    raw = rows_from(lambda x, y: (x * 30, y * 30, 200, 255), w, h)
    rle = rows_from(lambda x, y: (250, 10, 10, 200), w, h)
    l1 = make_layer("Base", (0, 0, h, w), raw, layer_id=1)
    l1["merged_alpha"] = False
    l1["b64"] = True
    l2 = make_layer("Rle", (0, 0, h, w), rle, layer_id=2, compression=1,
                    channel_ids=[0, 1, 2, -1])
    canvas = composite([l1, l2], w, h)
    build_psd("psb8.psb", 2, w, h, 3, [l1, l2], [], canvas)
    return {
        "width": w, "height": h, "depth": 8, "version": 2,
        "color_mode": "RGB", "channels": 3,
        "layers": [
            {"name": "Base", "depth": 0, "id": 1,
             "rect": {"top": 0, "left": 0, "bottom": h, "right": w},
             "opacity": 255, "visible": True, "blend_key": "norm", "clipping": 0},
            {"name": "Rle", "depth": 0, "id": 2,
             "rect": {"top": 0, "left": 0, "bottom": h, "right": w},
             "opacity": 255, "visible": True, "blend_key": "norm", "clipping": 0},
        ],
        "composite_sha256": rgba_sha256(canvas),
    }


def fixture_psb_rect():
    w, h = 64, 56
    top, left, bottom, right = 8, 16, 40, 48
    rw, rh = right - left, bottom - top
    layer_rows = rows_from(
        lambda x, y: ((x * 7 + y) % 256, (y * 11) % 256, (x * 3) % 256, 255),
        rw, rh)
    layer = make_layer("Offset", (top, left, bottom, right), layer_rows,
                       layer_id=1, channel_ids=[0, 1, 2, -1])
    canvas = composite([layer], w, h)
    build_psd("psb_rect.psb", 2, w, h, 3, [layer], [], canvas, channels=4)
    return {
        "width": w, "height": h, "depth": 8, "version": 2,
        "color_mode": "RGB", "channels": 4,
        "layers": [{"name": "Offset", "depth": 0, "id": 1,
                    "rect": {"top": top, "left": left,
                             "bottom": bottom, "right": right},
                    "opacity": 255, "visible": True, "blend_key": "norm",
                    "clipping": 0}],
        "composite_sha256": rgba_sha256(canvas),
        "channel_sha256": {"0": channels_sha(layer_rows)},
        "pixel_samples": [[left, top, "%02x%02x%02x%02x" % canvas[top][left]]],
    }


def fixture_zip():
    w, h = 8, 8
    px = rows_from(lambda x, y: (x * 20, y * 20, 60, 255), w, h)
    layer = make_layer("Zip", (0, 0, h, w), px, layer_id=1, compression=2)
    build_psd("zipchannel.psd", 1, w, h, 3, [layer], [], px)
    return {"width": w, "height": h, "depth": 8, "version": 1,
            "color_mode": "RGB", "channels": 3,
            "layers": [{"name": "Zip", "depth": 0, "id": 1,
                        "rect": {"top": 0, "left": 0, "bottom": h, "right": w},
                        "opacity": 255, "visible": True, "blend_key": "norm",
                        "clipping": 0}],
            "composite_sha256": rgba_sha256(px),
            "channel_sha256": {"0": channels_sha(px)},
            "pixel_samples": [[0, 0, "%02x%02x%02x%02x" % px[0][0]],
                              [w - 1, h - 1, "%02x%02x%02x%02x" % px[h - 1][w - 1]]]}


def fixture_zip_prediction():
    w, h = 16, 12
    base = rows_from(lambda x, y: ((x * 9 + y) % 256, (y * 7) % 256, 40, 255), w, h)
    tint = rows_from(lambda x, y: (250, 30, (x * 5) % 256, 255), 8, 6)
    l1 = make_layer("Base", (0, 0, h, w), base, layer_id=1, compression=3)
    l2 = make_layer("Tint", (3, 4, 9, 12), tint, layer_id=2, compression=3)
    canvas = composite([l1, l2], w, h)
    build_psd("zippred8.psd", 1, w, h, 3, [l1, l2], [], canvas)
    return {"width": w, "height": h, "depth": 8, "version": 1,
            "color_mode": "RGB", "channels": 3,
            "layers": [{"name": "Base", "depth": 0, "id": 1,
                        "rect": {"top": 0, "left": 0, "bottom": h, "right": w},
                        "opacity": 255, "visible": True, "blend_key": "norm",
                        "clipping": 0},
                       {"name": "Tint", "depth": 0, "id": 2,
                        "rect": {"top": 3, "left": 4, "bottom": 9, "right": 12},
                        "opacity": 255, "visible": True, "blend_key": "norm",
                        "clipping": 0}],
            "composite_sha256": rgba_sha256(canvas),
            "channel_sha256": {"0": channels_sha(base),
                               "1": channels_sha(tint)},
            "pixel_samples": [[0, 0, "%02x%02x%02x%02x" % canvas[0][0]],
                              [9, 10, "%02x%02x%02x%02x" % canvas[9][10]]]}


def fixture_indexed8():
    w, h = 8, 4
    indices = [[0, 1, 2, 255, 10, 20, 30, 40],
               [255, 128, 64, 32, 16, 8, 4, 3],
               [0, 255, 0, 255, 1, 2, 3, 4],
               [5, 6, 7, 8, 9, 250, 251, 252]]
    palette = (bytes(range(256))
               + bytes(255 - i for i in range(256))
               + bytes((i * 3) % 256 for i in range(256)))
    rows = [[(v, 0, 0, 255) for v in row] for row in indices]
    layer = make_layer("Pixels", (0, 0, h, w), rows, layer_id=1,
                       channel_ids=[0])
    canvas = []
    for row in indices:
        canvas.append([(palette[i], palette[256 + i], palette[512 + i], 255)
                       for i in row])
    build_psd("indexed8.psd", 1, w, h, 2, [layer], [], rows, palette=palette,
              channels=1)
    flat = bytes(v for row in indices for v in row)
    return {
        "width": w, "height": h, "depth": 8, "version": 1,
        "color_mode": "INDEXED", "channels": 1,
        "layers": [{"name": "Pixels", "depth": 0, "id": 1,
                    "rect": {"top": 0, "left": 0, "bottom": h, "right": w},
                    "opacity": 255, "visible": True, "blend_key": "norm",
                    "clipping": 0}],
        "palette_samples": [[0, 0, 255, 0], [1, 1, 254, 3],
                            [255, 255, 0, 253]],
        "merged_sha256": rgba_sha256(canvas),
        "channel_sha256": {"0": {"0": hashlib.sha256(flat).hexdigest()}},
        "pixel_samples": [[0, 0, "%02x%02x%02x%02x" % canvas[0][0]],
                          [3, 0, "%02x%02x%02x%02x" % canvas[0][3]]],
    }


def fixture_indexed16():
    w, h = 8, 4
    indices = [[0, 1, 2, 255, 10, 20, 30, 40],
               [255, 128, 64, 32, 16, 8, 4, 3],
               [0, 255, 0, 255, 1, 2, 3, 4],
               [5, 6, 7, 8, 9, 250, 251, 252]]
    palette = (bytes(range(256))
               + bytes(255 - i for i in range(256))
               + bytes((i * 3) % 256 for i in range(256)))
    rows16 = [[v * 257 for v in row] for row in indices]
    rgba8 = [[(palette[v], palette[256 + v], palette[512 + v], 255)
              for v in row] for row in indices]
    layer = make_layer("Pixels", (0, 0, h, w), rows16, layer_id=1,
                       channel_ids=[0], depth=16)
    layer["rgba8"] = rgba8
    build_psd("indexed16.psd", 1, w, h, 2, [layer], [], rows16, palette=palette,
              channels=1, depth=16)
    flat = b"".join(be("H", v) for row in rows16 for v in row)
    return {
        "width": w, "height": h, "depth": 16, "version": 1,
        "color_mode": "INDEXED", "channels": 1,
        "layers": [{"name": "Pixels", "depth": 0, "id": 1,
                    "rect": {"top": 0, "left": 0, "bottom": h, "right": w},
                    "opacity": 255, "visible": True, "blend_key": "norm",
                    "clipping": 0}],
        "palette_samples": [[0, 0, 255, 0], [1, 1, 254, 3],
                            [255, 255, 0, 253]],
        "merged_sha256": rgba_sha256(rgba8),
        "channel_sha256": {"0": {"0": hashlib.sha256(flat).hexdigest()}},
        "pixel_samples": [[0, 0, "%02x%02x%02x%02x" % rgba8[0][0]],
                          [3, 0, "%02x%02x%02x%02x" % rgba8[0][3]]],
    }


def fixture_outside():
    """A layer entirely outside the canvas: the backdrop must stay opaque."""
    w, h = 16, 16
    layer_rows = rows_from(lambda x, y: (220, 20, 20, 255), 4, 4)
    layer = make_layer("Outside", (100, 100, 104, 104), layer_rows,
                       layer_id=1, channel_ids=[0, 1, 2, -1])
    canvas = [[(0, 0, 0, 255) for _ in range(w)] for _ in range(h)]
    build_psd("outside.psd", 1, w, h, 3, [layer], [], canvas, channels=3)
    return {
        "width": w, "height": h, "depth": 8, "version": 1,
        "color_mode": "RGB", "channels": 3,
        "layers": [{"name": "Outside", "depth": 0, "id": 1,
                    "rect": {"top": 100, "left": 100, "bottom": 104,
                             "right": 104},
                    "opacity": 255, "visible": True, "blend_key": "norm",
                    "clipping": 0}],
        "composite_skip": "psd-tools composites onto a transparent backdrop; "
                          "this build follows the stored merged background",
        "channel_sha256": {"0": channels_sha(layer_rows)},
        "pixel_samples": [[0, 0, "000000ff"], [w - 1, h - 1, "000000ff"]],
    }


def fixture_rgb16():
    w, h = 12, 6
    rows16 = []
    for y in range(h):
        row = []
        for x in range(w):
            row.append((((x * 17 + y * 3) % 256) * 257,
                        ((y * 29 + x * 5) % 256) * 257,
                        ((x * 11 + y * 7) % 256) * 257,
                        255 * 257))
        rows16.append(row)
    rgba8 = [[(r >> 8, g >> 8, b >> 8, a >> 8) for r, g, b, a in row]
             for row in rows16]
    layer = make_layer("Deep", (0, 0, h, w), rows16, layer_id=1, depth=16,
                       compression=3)
    layer["rgba8"] = rgba8
    canvas = composite([layer], w, h)
    build_psd("rgb16.psd", 1, w, h, 3, [layer], [], rows16, depth=16,
              merged_compression=3)
    return {
        "width": w, "height": h, "depth": 16, "version": 1,
        "color_mode": "RGB", "channels": 3,
        "layers": [{"name": "Deep", "depth": 0, "id": 1,
                    "rect": {"top": 0, "left": 0, "bottom": h, "right": w},
                    "opacity": 255, "visible": True, "blend_key": "norm",
                    "clipping": 0}],
        "composite_sha256": rgba_sha256(canvas),
        "merged_sha256": rgba_sha256(canvas),
        "pixel_samples": [[0, 0, "%02x%02x%02x%02x" % canvas[0][0]],
                          [w - 1, h - 1,
                           "%02x%02x%02x%02x" % canvas[h - 1][w - 1]]],
    }


def fixture_cmyk8():
    w, h = 10, 8
    ink = rows_from(
        lambda x, y: ((x * 23 + 10) % 256, (y * 31 + 20) % 256,
                      (x * 11 + y * 7 + 30) % 256, (x * 5 + y * 3) % 128),
        w, h)
    # PSD stores CMYK inverted: 0 means full ink.
    stored = [[(255 - c, 255 - m, 255 - y_, 255 - k)
               for c, m, y_, k in row] for row in ink]
    rgba8 = [[(255 - min(255, c + k), 255 - min(255, m + k),
              255 - min(255, y_ + k), 255)
              for c, m, y_, k in row] for row in ink]
    layer = make_layer("Ink", (0, 0, h, w), stored, layer_id=1,
                       channel_ids=[0, 1, 2, 3])
    layer["rgba8"] = rgba8
    canvas = composite([layer], w, h)
    build_psd("cmyk8.psd", 1, w, h, 4, [layer], [], stored, channels=4)
    return {
        "width": w, "height": h, "depth": 8, "version": 1,
        "color_mode": "CMYK", "channels": 4,
        "layers": [{"name": "Ink", "depth": 0, "id": 1,
                    "rect": {"top": 0, "left": 0, "bottom": h, "right": w},
                    "opacity": 255, "visible": True, "blend_key": "norm",
                    "clipping": 0}],
        "merged_sha256": rgba_sha256(canvas),
        "composite_skip": "psd-tools/PIL uses multiplicative K, this build uses C+K",
        "pixel_samples": [[0, 0, "%02x%02x%02x%02x" % canvas[0][0]],
                          [w - 1, h - 1,
                           "%02x%02x%02x%02x" % canvas[h - 1][w - 1]]],
    }


def fixture_flat():
    w, h = 20, 12
    rgba = rows_from(lambda x, y: ((x * 10 + y) % 256, (y * 15) % 256, 90, 255),
                     w, h)
    layer = make_layer("Flattened", (0, 0, h, w), rgba, layer_id=1)
    build_psd("flat.psd", 1, w, h, 3, [layer], [], rgba,
              merged_compression=3)
    return {"width": w, "height": h, "depth": 8, "version": 1,
            "color_mode": "RGB", "channels": 3,
            "layers": [{"name": "Flattened", "depth": 0, "id": 1,
                        "rect": {"top": 0, "left": 0, "bottom": h, "right": w},
                        "opacity": 255, "visible": True, "blend_key": "norm",
                        "clipping": 0}],
            "composite_sha256": rgba_sha256(rgba),
            "merged_sha256": rgba_sha256(rgba),
            "channel_sha256": {"0": channels_sha(rgba)},
            "pixel_samples": [[0, 0, "%02x%02x%02x%02x" % rgba[0][0]],
                              [w - 1, h - 1,
                               "%02x%02x%02x%02x" % rgba[h - 1][w - 1]]]}


def fixture_masked():
    w, h = 12, 10
    rgba = rows_from(lambda x, y: (200, 100, 50, 255), w, h)
    mask_rows = [[255 if 3 <= x < 9 and 2 <= y < 8 else 0
                  for x in range(w)] for y in range(h)]
    mask = {"rect": (0, 0, h, w), "rows": mask_rows, "background": 0,
            "flags": 0, "compression": 1}
    layer = make_layer("Masked", (0, 0, h, w), rgba, layer_id=1, mask=mask)
    canvas = composite([layer], w, h, background=(255, 255, 255, 0))
    build_psd("masked.psd", 1, w, h, 3, [layer], [], canvas, channels=4)
    flat = bytes(v for row in mask_rows for v in row)
    return {"width": w, "height": h, "depth": 8, "version": 1,
            "color_mode": "RGB", "channels": 4,
            "layers": [{"name": "Masked", "depth": 0, "id": 1,
                        "rect": {"top": 0, "left": 0, "bottom": h, "right": w},
                        "opacity": 255, "visible": True, "blend_key": "norm",
                        "clipping": 0}],
            "merged_sha256": rgba_sha256(canvas),
            "composite_sha256": rgba_sha256(canvas),
            "pixel_samples": [[0, 0, "ffffff00"],
                              [5, 5, "c86432ff"]],
            "masks": {"0": {"bbox": [0, 0, w, h], "background_color": 0,
                            "sha256": hashlib.sha256(flat).hexdigest()}}}


def fixture_unknown_res():
    w, h = 16, 16
    px = rows_from(lambda x, y: (x * 8, y * 8, 128, 255), w, h)
    layer = make_layer("Only", (0, 0, h, w), px, layer_id=7)
    build_psd("unknown_res.psd", 1, w, h, 3, [layer],
              [(9999, "Mystery", b"\x01\x02\x03\x04\x05\x06\x07\x08"),
               (1005, "ResolutionInfo", resolution_info(72))], px)
    return {"width": w, "height": h, "depth": 8, "version": 1,
            "color_mode": "RGB", "channels": 3,
            "layers": [{"name": "Only", "depth": 0, "id": 7,
                        "rect": {"top": 0, "left": 0, "bottom": h, "right": w},
                        "opacity": 255, "visible": True, "blend_key": "norm",
                        "clipping": 0}],
            "warnings_expected": ["resource section: unknown resource 9999"]}


def _records_with_depth(records):
    """Attach a depth to each record using the same convention as the parser."""
    out = []
    depth = 0
    for rec in records:
        r2 = dict(rec)
        sec = rec.get("section", 0)
        if sec == 3:
            r2["_depth"] = depth
            out.append(r2)
            depth += 1
        elif sec in (1, 2):
            depth = max(0, depth - 1)
        else:
            r2["_depth"] = depth
            out.append(r2)
    return out


def _blend_onto_canvas(canvas, sub, key, opacity, width, height):
    """Blend a fully composited sub-canvas onto the parent canvas."""
    for y in range(height):
        for x in range(width):
            sr, sg, sb, sa = sub[y][x]
            if sa == 0:
                continue
            dr, dg, db, da = canvas[y][x]
            s = sa / 255.0 * (opacity / 255.0)
            if s <= 0.0:
                continue
            d = da / 255.0
            ao = s + d * (1 - s)
            out = []
            for cd, cs in ((dr / 255.0, sr / 255.0), (dg / 255.0, sg / 255.0),
                           (db / 255.0, sb / 255.0)):
                b = _blend(key, cd, cs)
                cs2 = (1 - d) * cs + d * b
                out.append(0.0 if ao == 0 else (s * cs2 + (1 - s) * d * cd) / ao)
            canvas[y][x] = tuple(_round8(v) for v in out) + (_round8(ao),)


def composite_groups(records, width, height, background=(0, 0, 0, 0)):
    """Group-aware reference compositor used by the group fixtures."""
    items = _records_with_depth(records)
    return _composite_range(items, 0, len(items), width, height, background)[0]


def _composite_range(items, start, end, width, height, background):
    canvas = [[background for _ in range(width)] for _ in range(height)]
    i = start
    while i < end:
        layer = items[i]
        is_group = not layer.get("rgba") and layer.get("section", 0) != 0
        if is_group:
            gd = layer["_depth"]
            j = i + 1
            while j < end and items[j]["_depth"] > gd:
                j += 1
            raw_key = layer["blend"]
            key = raw_key if raw_key in BLEND_KEYS or raw_key == "pass" else "norm"
            if key == "pass":
                sub, _ = _composite_range(items, i + 1, j, width, height, background)
                for y in range(height):
                    for x in range(width):
                        sr, sg, sb, sa = sub[y][x]
                        if sa == 0:
                            continue
                        dr, dg, db, da = canvas[y][x]
                        s = sa / 255.0
                        d = da / 255.0
                        ao = s + d * (1 - s)
                        out = []
                        for cd, cs in ((dr / 255.0, sr / 255.0),
                                       (dg / 255.0, sg / 255.0),
                                       (db / 255.0, sb / 255.0)):
                            b = _blend("norm", cd, cs)
                            cs2 = (1 - d) * cs + d * b
                            out.append(0.0 if ao == 0 else
                                       (s * cs2 + (1 - s) * d * cd) / ao)
                        canvas[y][x] = tuple(_round8(v) for v in out) + (_round8(ao),)
            else:
                sub, _ = _composite_range(items, i + 1, j, width, height,
                                          (0, 0, 0, 0))
                _blend_onto_canvas(canvas, sub, key, layer["opacity"], width, height)
            i = j
        elif layer.get("rgba"):
            if not layer["visible"]:
                i += 1
                continue
            key = layer["blend"] if layer["blend"] in BLEND_KEYS else "norm"
            top, left, bottom, right = layer["rect"]
            opacity = layer["opacity"]
            for y in range(bottom - top):
                cy = top + y
                if not (0 <= cy < height):
                    continue
                for x in range(right - left):
                    cx = left + x
                    if not (0 <= cx < width):
                        continue
                    sr, sg, sb, sa = layer.get("rgba8", layer["rgba"])[y][x]
                    dr, dg, db, da = canvas[cy][cx]
                    s = sa / 255.0 * (opacity / 255.0)
                    if s <= 0.0:
                        continue
                    d = da / 255.0
                    ao = s + d * (1 - s)
                    out = []
                    for cd, cs in ((dr / 255.0, sr / 255.0), (dg / 255.0, sg / 255.0),
                                   (db / 255.0, sb / 255.0)):
                        b = _blend(key, cd, cs)
                        cs2 = (1 - d) * cs + d * b
                        out.append(0.0 if ao == 0 else
                                   (s * cs2 + (1 - s) * d * cd) / ao)
                    canvas[cy][cx] = tuple(_round8(v) for v in out) + (_round8(ao),)
            i += 1
        else:
            i += 1
    return canvas, True


def _group_fixture(filename, key, opacity):
    w, h = 16, 16
    base = rows_from(lambda x, y: (200, 100, 50, 255), w, h)
    inner = rows_from(lambda x, y: (90, 210, 150, 255), w, h)
    base_layer = make_layer("Base", (0, 0, h, w), base, layer_id=1)
    child = make_layer("Inner", (0, 0, h, w), inner, layer_id=3)
    header = make_layer("G", (0, 0, 0, 0), [], blend=key, layer_id=2, section=3,
                        luni="G", opacity=opacity)
    divider = make_layer("G", (0, 0, 0, 0), [], blend=key, layer_id=0, section=1,
                         opacity=opacity)
    records = [base_layer, header, child, divider]
    canvas = composite_groups(records, w, h)
    build_psd(filename, 1, w, h, 3, records, [], canvas)
    return {"width": w, "height": h, "depth": 8, "version": 1,
            "color_mode": "RGB", "channels": 3,
            "layers": [
                {"name": "Base", "depth": 0, "id": 1,
                 "rect": {"top": 0, "left": 0, "bottom": h, "right": w},
                 "opacity": 255, "visible": True, "blend_key": "norm",
                 "clipping": 0},
                {"name": "G", "depth": 0, "id": 2,
                 "rect": {"top": 0, "left": 0, "bottom": 0, "right": 0},
                 "opacity": opacity, "visible": True, "blend_key": key,
                 "clipping": 0},
                {"name": "Inner", "depth": 1, "id": 3,
                 "rect": {"top": 0, "left": 0, "bottom": h, "right": w},
                 "opacity": 255, "visible": True, "blend_key": "norm",
                 "clipping": 0},
            ],
            "composite_sha256": rgba_sha256(canvas),
            "pixel_samples": [[0, 0, "%02x%02x%02x%02x" % canvas[0][0]],
                              [w - 1, h - 1,
                               "%02x%02x%02x%02x" % canvas[h - 1][w - 1]]]}


def fixture_groupmul():
    return _group_fixture("groupmul.psd", "mul ", 255)


def fixture_groupopacity():
    return _group_fixture("groupop.psd", "norm", 128)


def fixture_effect():
    w, h = 8, 8
    px = rows_from(lambda x, y: (10, 20, 30, 255), w, h)
    layer = make_layer("Styled", (0, 0, h, w), px, layer_id=1,
                       extra_blocks=[("TySh", bytes(12))])
    build_psd("effect.psd", 1, w, h, 3, [layer], [], px)
    return {"width": w, "height": h, "depth": 8, "version": 1,
            "color_mode": "RGB", "channels": 3,
            "layers": [{"name": "Styled", "depth": 0, "id": 1,
                        "rect": {"top": 0, "left": 0, "bottom": h, "right": w},
                        "opacity": 255, "visible": True, "blend_key": "norm",
                        "clipping": 0}],
            "warnings_expected": [
                "layer Styled: text layer present but not rendered"]}


def main():
    os.makedirs(TESTDATA, exist_ok=True)
    builders = [
        ("rgb8.psd", fixture_rgb8),
        ("rle8.psd", fixture_rle8),
        ("layers3.psd", fixture_layers3),
        ("blend.psd", fixture_blend),
        ("psb8.psb", fixture_psb8),
        ("psb_rect.psb", fixture_psb_rect),
        ("zipchannel.psd", fixture_zip),
        ("zippred8.psd", fixture_zip_prediction),
        ("unknown_res.psd", fixture_unknown_res),
        ("flat.psd", fixture_flat),
        ("rgb16.psd", fixture_rgb16),
        ("cmyk8.psd", fixture_cmyk8),
        ("indexed8.psd", fixture_indexed8),
        ("indexed16.psd", fixture_indexed16),
        ("outside.psd", fixture_outside),
        ("masked.psd", fixture_masked),
        ("groupmul.psd", fixture_groupmul),
        ("groupop.psd", fixture_groupopacity),
        ("effect.psd", fixture_effect),
    ]
    expected = {}
    for filename, builder in builders:
        print("generating", filename)
        expected[filename] = builder()
    path = os.path.join(TESTDATA, "expected.json")
    text = json.dumps(expected, ensure_ascii=False, indent=2, sort_keys=True)
    with open(path, "wb") as fp:
        fp.write(text.encode("utf-8") + b"\n")
    print("wrote", os.path.relpath(path, ROOT))


if __name__ == "__main__":
    main()
