"""Check the exported before/after pixels and the app events for the same two gestures."""
from pathlib import Path
import re
import sys
import uuid

from PIL import Image, ImageOps


def trace(path, group):
    pattern = re.compile(
        r"I1_CONTROL (testSupplementalViews) (\d+\.\d+) " + group +
        r"-([a-z-]+)(?: scope=([0-9a-fA-F-]{36}))?"
    )
    rows = []
    for line in path.read_text(encoding="utf-8", errors="replace").splitlines():
        match = pattern.fullmatch(line.strip())
        if match:
            rows.append((float(match[2]), match[3], match[4]))
    return rows


def validate_shared_scope(runner, app, group):
    scopes = [scope for _, _, scope in (*runner, *app)]
    if not scopes or all(scope is None for scope in scopes):
        return
    if any(scope is None for scope in scopes):
        raise ValueError(f"{group}: mixed scoped and legacy events")
    try:
        canonical = {str(uuid.UUID(scope)) for scope in scopes}
    except (ValueError, TypeError, AttributeError) as error:
        raise ValueError(f"{group}: invalid event UUID") from error
    if len(canonical) != 1:
        raise ValueError(f"{group}: events reused across UUID scopes")


def check_gesture(root, group):
    runner = trace(root / "xcode-test.log", group)
    markers = ["scroll-prepare", "scroll-start", "last-visible", "scroll-end"]
    if [event for _, event, _ in runner] != markers:
        raise ValueError(f"{group}: missing or repeated swipe markers")
    ready, start, last, end = [t for t, _, _ in runner]
    if not ready < start < last < end:
        raise ValueError(f"{group}: invalid swipe order")
    # Ignore other launches and the disappearance when closing the menu or terminating.
    app = trace(root / "app-timeline.log", group)
    validate_shared_scope(runner, app, group)
    before = [event for t, event, _ in app if ready < t < start]
    during = [event for t, event, _ in app if start < t < end]
    if before[-1:] != ["hint-shown"] or during[-1:] != ["hint-hidden"]:
        raise ValueError(f"{group}: no visible-to-hidden transition in this swipe")
    print(f"{group}: shown before {start:.3f}, last hittable {last:.3f}, hidden by {end:.3f}")


def shot(folder, name):
    path, = [p for p in folder.glob("*.png") if p.stem.split("_", 1)[0] == name]
    with Image.open(path) as source:
        return ImageOps.exif_transpose(source).convert("RGB")


def check_edge(image, side, visible):
    # The UI suite uses a 390 x 844 pt iPhone 13 Pro. Read the attached frame, not the AX tree.
    house = side == "bottom"
    width, height = (844, 390) if house else (390, 844)
    scale = image.width / width
    if image.height != height * scale or scale < 2:
        raise ValueError(f"{side}: unexpected screenshot orientation or size")
    background = (247, 239, 224) if house else (250, 239, 223)

    def pixel(inward, across):
        if house:  # menu left 47, width 238, bottom clearance 25 + border 2
            x, y = 47 + 119 + across, height - 27 - inward
        else:  # tab top 109, height 44
            x, y = (inward if side == "left" else width - inward), 109 + 22 + across
        return image.getpixel((int(x * scale), int(y * scale)))

    def clear(inward, across):
        return all(abs(a - b) <= 3 for a, b in zip(pixel(inward, across), background))

    # With no hint, the last house has a blank center below its label. Room tabs
    # have a 12 pt outer inset. A stale arrow or its tip would interrupt these strips.
    if not visible:
        if not all(clear(d, a) for d in range(2, 12) for a in range(-7, 8)):
            raise ValueError(f"{side}: expected a clear edge")
        return

    # Sample the tip and both outward-facing strokes plus the empty notch and margin.
    tip = (3 if house else 4) + 14 - 9.2
    for a in (-3, 0, 3):
        if max(pixel(tip + abs(a), a)) > 100:
            raise ValueError(f"{side}: missing or reversed arrow")
    if not clear(tip + 4, 0) or not all(clear(2, a) for a in range(-7, 8)):
        raise ValueError(f"{side}: arrow margin or notch obscured")
    if not house and not all(clear(d, a) for d in range(1, 17) for a in (-8, -6, 6, 8)):
        raise ValueError(f"{side}: text visible behind arrow")


def verify(root):
    for group in ("houses", "rooms"):
        check_gesture(root, group)
    check_edge(shot(root / "supplemental", "i1-extra-house-menu-landscape"), "bottom", True)
    check_edge(shot(root / "scroll", "i1-scroll-houses-end-landscape"), "bottom", False)
    for folder, name, at_end in (("supplemental", "i1-extra-room-overflow", False),
                                 ("scroll", "i1-scroll-rooms-end", True)):
        image = shot(root / folder, name)
        check_edge(image, "left", at_end)
        check_edge(image, "right", not at_end)
    print("PASS scroll pixels: house down to clear, room right to left")


if __name__ == "__main__":
    verify(Path(sys.argv[1]))
