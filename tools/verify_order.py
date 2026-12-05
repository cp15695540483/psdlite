#!/usr/bin/env python3
"""Compare the stored merged image with the layer composite.

    python tools/verify_order.py testdata/flat.psd

Renders the document twice through the CLI: once from layer records, once with
`composite --fast`, which returns the merged Image Data Section. Prints the
ratio of differing pixels. A ratio near zero means the record order used by
`src/composite.mbt` agrees with the pixels Photoshop stored; a high ratio on a
real file is the signal to reverse the accumulation order.

A channel tolerance of 1 absorbs the last-bit rounding difference between our
integer compositor and Photoshop's float pipeline, which flips 8-bit values on
soft edges without changing the picture.

Exit codes: 0 within threshold, 1 above threshold, 2 no merged image.
"""

import argparse
import os
import subprocess
import sys
import tempfile

sys.stdout.reconfigure(encoding="utf-8")

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

from dump_png import read_png

COMMAND = ["moon", "run", "cmd/main", "--target", "wasm-gc", "--"]
CHANNEL_TOLERANCE = 1


def run(args):
    result = subprocess.run(COMMAND + args, cwd=ROOT, capture_output=True,
                            text=True)
    if result.returncode != 0:
        sys.stderr.write(result.stdout)
        sys.stderr.write(result.stderr)
        raise SystemExit("command failed: %s" % " ".join(args))
    return result.stdout


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("psd", help="PSD file to verify")
    parser.add_argument("--threshold", type=float, default=0.01,
                        help="allowed differing-pixel ratio (default 0.01)")
    args = parser.parse_args()

    psd = os.path.abspath(args.psd)
    if not os.path.exists(psd):
        raise SystemExit("missing file: %s" % psd)

    info = run(["info", psd, "--verbose"])
    if "merged=yes" not in info:
        print("SKIP: no merged image in %s" % os.path.basename(psd))
        return 2

    with tempfile.TemporaryDirectory() as tmp:
        layered = os.path.join(tmp, "layers.png")
        merged = os.path.join(tmp, "merged.png")
        run(["composite", psd, "-o", layered])
        run(["composite", psd, "-o", merged, "--fast"])
        width, height, raw_layers = read_png(layered)
        width2, height2, raw_merged = read_png(merged)

    if (width, height) != (width2, height2):
        raise SystemExit("size mismatch: %dx%d != %dx%d" % (
            width, height, width2, height2))

    total = width * height
    differing = 0
    max_delta = 0
    for offset in range(0, total * 4, 4):
        delta = max(abs(raw_layers[offset + i] - raw_merged[offset + i])
                    for i in range(4))
        max_delta = max(max_delta, delta)
        if delta > CHANNEL_TOLERANCE:
            differing += 1
    ratio = differing / total if total else 0.0

    print("size=%dx%d" % (width, height))
    print("differing_pixels=%d total=%d ratio=%.6f max_delta=%d" % (
        differing, total, ratio, max_delta))
    if ratio > args.threshold:
        print("ORDER SUSPECT: layer composite differs from the merged image")
        return 1
    print("order consistent with the merged image")
    return 0


if __name__ == "__main__":
    sys.exit(main())
