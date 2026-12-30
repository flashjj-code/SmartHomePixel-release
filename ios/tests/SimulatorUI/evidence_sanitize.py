"""Decode, QR-screen, and re-encode candidate PNGs without metadata."""
from pathlib import Path


class MissingSanitizerDependency(RuntimeError):
    pass


def sanitize_png(source: Path, target: Path) -> None:
    try:
        import zxingcpp
        from PIL import Image
    except ImportError:
        raise MissingSanitizerDependency("QR screening dependencies are unavailable") from None

    with Image.open(source) as image:
        if image.format != "PNG":
            raise ValueError("curated screenshot is not PNG")
        image.load()
        clean = image.convert("RGBA")
        clean.info.clear()
        pixels = clean.tobytes()
        if zxingcpp.read_barcodes(clean):
            raise ValueError("candidate screenshot contains a QR or barcode")
        size = clean.size
        clean.save(target, format="PNG", pnginfo=None, exif=b"")

    with Image.open(target) as check:
        check.load()
        if check.size != size or check.mode != "RGBA" or check.tobytes() != pixels:
            raise ValueError("sanitized screenshot pixels changed")
        if check.info:
            raise ValueError("sanitized screenshot retained metadata")
