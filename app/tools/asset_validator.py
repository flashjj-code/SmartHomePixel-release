"""Audit GPU-baked all-off test fixtures. Requires Pillow."""
import argparse
import json
from pathlib import Path

from PIL import Image


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--mode", choices=["basic"], default="basic")
    parser.add_argument("--assets", type=Path, required=True)
    parser.add_argument("--night-base", type=Path)
    parser.add_argument("--out", type=Path, required=True)
    args = parser.parse_args()
    source = args.night_base or args.assets / "night_base.png"
    errors = []
    result = {"mode": args.mode, "source": str(source), "errors": errors}
    if (args.assets / "living-room-night.png").exists():
        errors.append("lit reference in runtime assets")
    try:
        with Image.open(source) as image:
            visible = bright = nonblack = 0
            rgba = image.convert("RGBA")
            for r, g, b, a in zip(*(band.tobytes() for band in rgba.split())):
                if a:
                    visible += 1
                    nonblack += max(r, g, b) > 0
                    bright += max(r, g, b) >= 192 or (r >= 144 and r > b)
            result.update(size=image.size, visible_pixels=visible, bright_pixels=bright)
            if not nonblack or bright:
                errors.append("blank or bright night base")
    except OSError as exc:
        errors.append(str(exc))
    result["status"] = "FAIL" if errors else "PASS"
    args.out.parent.mkdir(parents=True, exist_ok=True)
    args.out.write_text(json.dumps(result, indent=2), encoding="utf-8")
    print(json.dumps(result))
    return int(bool(errors))


if __name__ == "__main__":
    raise SystemExit(main())
