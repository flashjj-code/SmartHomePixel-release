"""Copy only explicitly named UI evidence from Apple's attachment export."""
import json
from pathlib import Path
import shutil
import sys


source, destination = map(Path, sys.argv[1:3])
test_status = int(sys.argv[3])
diagnostic = sys.argv[4] == "true"
destination.mkdir(parents=True, exist_ok=True)


def attachments(value):
    if isinstance(value, list):
        for item in value:
            yield from attachments(item)
    elif isinstance(value, dict):
        if "exportedFileName" in value:
            yield value
        for child in value.values():
            yield from attachments(child)


manifest = json.loads((source / "manifest.json").read_text(encoding="utf-8"))
index = []
for attachment in attachments(manifest):
    name = attachment.get("suggestedHumanReadableName", "")
    path = source / Path(attachment["exportedFileName"]).name
    suffix = path.suffix.lower()
    hierarchy = diagnostic and name.startswith("i1-diagnostic-hierarchy") and suffix == ".txt"
    if not hierarchy and (not name.startswith("i1-") or suffix != ".png"):
        continue
    if not diagnostic and name.startswith("i1-diagnostic-"):
        continue
    safe_name = Path(name).name
    if not safe_name.endswith(suffix):
        safe_name += suffix
    output = destination / safe_name
    if output.exists():
        raise ValueError(f"Duplicate screenshot: {safe_name}")
    shutil.copyfile(path, output)
    index.append(safe_name)
(destination / "index.json").write_text(json.dumps(sorted(index), indent=2), encoding="utf-8")
if test_status == 0 and not diagnostic and len(index) != 15:
    raise ValueError(f"Expected fifteen explicitly named screenshots, got {len(index)}")
