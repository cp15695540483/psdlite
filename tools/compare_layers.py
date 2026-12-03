"""Compare `psdlite layers` text output with testdata/expected.json."""

import json
import re
import subprocess
import sys

PATTERN = re.compile(
    r'index=(\d+) depth=(\d+) name="(.*)" id=(-?\d+) '
    r"rect=\((-?\d+),(-?\d+),(-?\d+),(-?\d+)\) blend=(.*) "
    r"opacity=(\d+) visible=(true|false) clipping=(\d+)"
)


def rows_from_output(text):
    rows = []
    for line in text.strip().splitlines():
        match = PATTERN.match(line)
        if not match:
            raise SystemExit("unparsed line: " + line)
        g = match.groups()
        rows.append(
            {
                "depth": int(g[1]),
                "name": g[2],
                "id": int(g[3]),
                "rect": {
                    "top": int(g[4]),
                    "left": int(g[5]),
                    "bottom": int(g[6]),
                    "right": int(g[7]),
                },
                "blend_key": g[8],
                "opacity": int(g[9]),
                "visible": g[10] == "true",
                "clipping": int(g[11]),
            }
        )
    return rows


def main():
    expected = json.load(open("testdata/expected.json", encoding="utf-8"))
    failures = 0
    for name, sample in expected.items():
        if not sample.get("layers"):
            continue
        proc = subprocess.run(
            ["moon", "run", "cmd/main", "--target", "wasm-gc", "--", "layers", "testdata/" + name],
            capture_output=True,
            text=True,
        )
        if proc.returncode != 0:
            print(f"FAIL {name}: exit {proc.returncode}")
            failures += 1
            continue
        rows = rows_from_output(proc.stdout)
        if len(rows) != len(sample["layers"]):
            print(f"FAIL {name}: {len(rows)} rows, expected {len(sample['layers'])}")
            failures += 1
            continue
        for i, (row, want) in enumerate(zip(rows, sample["layers"])):
            for key in ("depth", "name", "id", "blend_key", "opacity", "visible", "clipping", "rect"):
                if row[key] != want[key]:
                    print(f"FAIL {name}[{i}].{key}: {row[key]!r} != {want[key]!r}")
                    failures += 1
        print(f"OK {name}")
    if failures:
        raise SystemExit(1)
    print("all layer stacks matched")


if __name__ == "__main__":
    main()
