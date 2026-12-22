"""Compare capture UI color declarations to the ratified style A tokens."""
import re
import subprocess
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
STYLE = ROOT / "app/ui/capture/capture_style.gd"
SOURCE = subprocess.check_output(
    ["git", "show", "630f488:docs/design/UI-DESIGN-TOKENS.md"], cwd=ROOT, encoding="utf-8",
)
day = dict(re.findall(r"\| `--c-([a-z-]+)` \| `(#[0-9a-f]{6})`", SOURCE))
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
