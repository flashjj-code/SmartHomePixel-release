"""Compare capture UI color declarations to the ratified style A tokens."""
import re
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
STYLE = ROOT / "app/ui/capture/capture_style.gd"
# Day colors from the release design tokens. Keep independent of the implementation.
day = {
    "stage-bg": "#161b27",
    "surface": "#f7efe0",
    "surface-sunken": "#d9ccb6",
    "ink": "#3a281b",
    "ink-sub": "#6b5240",
    "line": "#5a3d27",
    "accent": "#a5621d",
    "on-accent": "#fff8ec",
    "focus": "#4da3ff",
}
names = {
    "STAGE": "stage-bg", "SURFACE": "surface", "SUNKEN": "surface-sunken",
    "INK": "ink", "SECONDARY": "ink-sub", "LINE": "line", "ACCENT": "accent",
    "ON_ACCENT": "on-accent", "FOCUS": "focus",
}
declared = dict(re.findall(r'const (\w+) := Color\("(#[0-9a-f]{6})"\)', STYLE.read_text(encoding="utf-8")))
assert declared == {name: day[token] for name, token in names.items()}, "style A color drift"
for path in STYLE.parent.glob("*.gd"):
    if path != STYLE:
        assert "Color(" not in path.read_text(encoding="utf-8"), path.name
print("PASS: capture colors match style A day values and live in the theme source")
