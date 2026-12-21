#!/usr/bin/env python3
"""Build SkyAbove’s city list. Dependencies and usage in Documentation/Map.md."""

import argparse
import hashlib
from pathlib import Path
import struct
import subprocess

import shapefile

# Pin the edition because the upstream URL tracks the latest data.
ARCHIVE = "ne_10m_populated_places.zip"
SHA256 = "cd149186f03d2603e0410da399b980a4357d0ac32d3a2305a49ed3dffcc41d7b"


def build(folder, target):
    folder.mkdir(parents=True, exist_ok=True)
    path = folder / ARCHIVE
    if not path.exists():
        url = f"https://naturalearth.s3.amazonaws.com/10m_cultural/{ARCHIVE}"
        subprocess.run(["curl", "-fSL", "--retry", "2", "-o", path, url], check=True)
    if hashlib.sha256(path.read_bytes()).hexdigest() != SHA256:
        raise ValueError(f"Unexpected SHA-256. Check for upstream changes in {path}.")

    rows = []
    with shapefile.Reader(str(path)) as reader:
        fields = ["NAME", "ADM1NAME", "ADM0NAME", "POP_MAX"]
        for row in reader.iterShapeRecords(fields=fields):
            city = row.record
            country = "United States" if city.ADM0NAME == "United States of America" else city.ADM0NAME
            lon, lat = row.shape.points[0]
            rows.append((max(0, city.POP_MAX), lat, lon, city.NAME, city.ADM1NAME, country))

    # MapData reads the highest population first for search and label priority.
    buf = bytearray(struct.pack("<4sH", b"SKY2", len(rows)))
    for population, lat, lon, *names in sorted(rows, reverse=True):
        buf.extend(struct.pack("<Iff", population, lat, lon))
        for name in names:
            b = name.strip().encode("utf-8")
            buf.extend(struct.pack("<B", len(b)) + b)
    target.write_bytes(buf)
    print(target, len(rows), "places,", len(buf), "bytes")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("cache", type=Path, help="Folder for the original Natural Earth download")
    parser.add_argument("--output", type=Path, default=Path(__file__).resolve().parents[1] /
                        "Sources/SkyAbove/Resources/cities.bin")
    args = parser.parse_args()
    build(args.cache, args.output)
