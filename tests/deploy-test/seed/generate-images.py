#!/usr/bin/env python3
"""Generate tiny deterministic JPEGs for the CI deploy-test MinIO seed.

Usage: generate-images.py [output_dir] [count]

Kept dependency-light (Pillow only) so GitHub-hosted runners can run it with
a single `pip install pillow`. Images are deliberately small (64x48) — the
deploy test validates the mount/union/import pipeline, not thumbnailing at
scale.
"""
from __future__ import annotations

import os
import random
import sys

try:
    from PIL import Image
except ImportError:  # pragma: no cover
    print("Pillow is required: python3 -m pip install pillow", file=sys.stderr)
    sys.exit(1)


def main() -> int:
    out_dir = sys.argv[1] if len(sys.argv) > 1 else "images"
    count = int(sys.argv[2]) if len(sys.argv) > 2 else 12
    os.makedirs(out_dir, exist_ok=True)
    rng = random.Random(42)  # deterministic CI output
    for i in range(count):
        r, g, b = rng.randint(16, 240), rng.randint(16, 240), rng.randint(16, 240)
        img = Image.new("RGB", (64, 48), (r, g, b))
        # Sprinkle a few contrasting pixels so the JPEGs are not flat color.
        for _ in range(24):
            x, y = rng.randrange(64), rng.randrange(48)
            img.putpixel((x, y), (255 - r, 255 - g, 255 - b))
        img.save(os.path.join(out_dir, f"test-image-{i:03d}.jpg"), "JPEG", quality=85)
    print(f"generated {count} test JPEGs in {out_dir}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
