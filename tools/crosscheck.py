#!/usr/bin/env python3
"""Cross-check testdata/expected.json against psd-tools.

    python tools/crosscheck.py

Prints SKIP and exits 0 when psd-tools is not installed. psd-tools 1.27
cannot open PSB files, so those samples are reported as SKIP as well.
"""

import hashlib
import json
import os
import struct
import sys

sys.stdout.reconfigure(encoding="utf-8")

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
TESTDATA = os.path.join(ROOT, "testdata")

BLEND_KEYS = {
    "NORMAL": "norm",
    "MULTIPLY": "mul ",
    "SCREEN": "scrn",
    "OVERLAY": "over",
    "DARKEN": "dark",
    "LIGHTEN": "lite",
    "DIFFERENCE": "diff",
    "LINEAR_DODGE": "lddg",
    "DISSOLVE": "diss",
    "PASS_THROUGH": "pass",
}


def flatten(layers, depth=0):
    out = []
    for layer in layers:
        out.append(
            {
                "name": layer.name,
                "is_group": layer.is_group(),
                "depth": depth,
                "rect": {
                    "left": layer.bbox[0],
                    "top": layer.bbox[1],
                    "right": layer.bbox[2],
                    "bottom": layer.bbox[3],
                },
                "opacity": layer.opacity,
                "visible": bool(layer.visible),
                "blend_key": BLEND_KEYS.get(layer.blend_mode.name, layer.blend_mode.name),
            }
        )
        if layer.is_group():
            out.extend(flatten(layer, depth + 1))
    return out


def compare_layers(expected, actual):
    problems = []
    if len(expected) != len(actual):
        problems.append("layer count %d != %d" % (len(expected), len(actual)))
    for i, (want, got) in enumerate(zip(expected, actual)):
        keys = ("name", "depth", "rect", "opacity", "visible", "blend_key")
        for key in keys:
            if key == "rect" and got.get("is_group"):
                # psd-tools derives a group's bbox from its children; the
                # record itself stores an empty rect, so the two cannot match.
                continue
            if want[key] != got[key]:
                problems.append("layer[%d].%s: %r != %r" % (i, key, want[key], got[key]))
    return problems


def _sample(plane, index, depth):
    if depth == 16:
        return struct.unpack_from(">H", plane, index * 2)[0] >> 8
    return plane[index]


def merged_rgba(psd):
    header = psd._record.header
    planes = psd._record.image_data.get_data(header, split=True)
    width, height = header.width, header.height
    depth = header.depth
    mode = psd.color_mode.name
    palette = psd._record.color_mode_data.value
    out = bytearray()
    for y in range(height):
        for x in range(width):
            i = y * width + x
            if mode == "RGB":
                r, g, b = (_sample(planes[j], i, depth) for j in range(3))
            elif mode == "Grayscale":
                r = g = b = _sample(planes[0], i, depth)
            elif mode == "CMYK":
                c, m, y_, k = (255 - _sample(planes[j], i, depth)
                               for j in range(4))
                r = 255 - min(255, c + k)
                g = 255 - min(255, m + k)
                b = 255 - min(255, y_ + k)
            else:
                index = _sample(planes[0], i, depth)
                r = palette[index]
                g = palette[256 + index]
                b = palette[512 + index]
            alpha = 255
            alpha_plane = {"RGB": 3, "Grayscale": 1, "Indexed": 1, "CMYK": 4}
            if len(planes) > alpha_plane.get(mode, 99):
                alpha = _sample(planes[alpha_plane[mode]], i, depth)
            out.extend((r, g, b, alpha))
    return bytes(out)


def composite_rgba(image):
    if image.mode != "RGBA":
        image = image.convert("RGBA")
    return image.tobytes()


def main():
    expected_path = os.path.join(TESTDATA, "expected.json")
    with open(expected_path, encoding="utf-8") as fp:
        expected = json.load(fp)
    try:
        from psd_tools import PSDImage
    except ImportError:
        print("SKIP: psd-tools not installed")
        return 0

    failures = 0
    for filename, want in expected.items():
        path = os.path.join(TESTDATA, filename)
        if not os.path.exists(path):
            print("FAIL %s: missing fixture" % filename)
            failures += 1
            continue
        if filename.endswith(".psb"):
            print("SKIP %s: psd-tools 1.27 supports PSD headers only" % filename)
            continue
        psd = PSDImage.open(path)
        problems = []
        if psd.size != (want["width"], want["height"]):
            problems.append("size %r != %r" % (psd.size, (want["width"], want["height"])))
        if psd.version != want["version"]:
            problems.append("version %r != %r" % (psd.version, want["version"]))
        if psd.color_mode.name != want["color_mode"]:
            problems.append("color_mode %r != %r" % (psd.color_mode.name, want["color_mode"]))
        layers = flatten(psd._layers)
        problems.extend(compare_layers(want["layers"], layers))
        if "channel_sha256" in want:
            for layer in psd._layers:
                names = [item["name"] for item in want["layers"]]
                if layer.name not in names:
                    continue
                li = names.index(layer.name)
                per_layer = want["channel_sha256"].get(str(li))
                if not per_layer:
                    continue
                for info, channel in zip(layer._record.channel_info,
                                         layer._channels):
                    key = str(info.id)
                    if key not in per_layer:
                        continue
                    raw = channel.get_data(layer.width, layer.height,
                                           psd.depth, psd.version)
                    digest = hashlib.sha256(raw).hexdigest()
                    if digest != per_layer[key]:
                        problems.append("layer[%d].channel[%s] %s != %s" % (
                            li, key, digest, per_layer[key]))
        if "masks" in want:
            for li, layer in enumerate(psd._layers):
                spec = want["masks"].get(str(li))
                if not spec:
                    continue
                mask = layer.mask
                if mask is None:
                    problems.append("layer[%d] has no mask" % li)
                    continue
                if list(mask.bbox) != spec["bbox"]:
                    problems.append("layer[%d].mask bbox %r != %r" % (
                        li, list(mask.bbox), spec["bbox"]))
                if mask.background_color != spec["background_color"]:
                    problems.append("layer[%d].mask background %r != %r" % (
                        li, mask.background_color, spec["background_color"]))
                image = mask.topil()
                digest = hashlib.sha256(image.tobytes()).hexdigest()
                if digest != spec["sha256"]:
                    problems.append("layer[%d].mask %s != %s" % (
                        li, digest, spec["sha256"]))
        if "merged_sha256" in want:
            digest = hashlib.sha256(merged_rgba(psd)).hexdigest()
            if digest != want["merged_sha256"]:
                problems.append("merged %s != %s" % (digest, want["merged_sha256"]))
        if "composite_sha256" in want:
            digest = hashlib.sha256(composite_rgba(
                psd.composite(ignore_preview=True))).hexdigest()
            if digest != want["composite_sha256"]:
                problems.append("composite %s != %s" % (digest, want["composite_sha256"]))
        elif "composite_skip" in want:
            print("  note: composite skipped for %s (%s)" % (filename, want["composite_skip"]))
        if "expect_error" in want:
            pass  # psdlite rejects this fixture on purpose, psd-tools may not
        if problems:
            failures += 1
            print("FAIL %s" % filename)
            for problem in problems:
                print("  " + problem)
        else:
            print("OK %s" % filename)
    if failures:
        print("%d sample(s) failed" % failures)
        return 1
    print("all samples matched")
    return 0


if __name__ == "__main__":
    sys.exit(main())
