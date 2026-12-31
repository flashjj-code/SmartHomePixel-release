"""Project-only Windows wheels. Never mix native modules across interpreters."""
import pathlib
import site
import sys
import sysconfig

TOOLS = pathlib.Path(__file__).resolve().parents[2] / ".tools"
RUNTIME = TOOLS / "pc" / (sys.implementation.cache_tag + "-" + sysconfig.get_platform())
ACTIVE = RUNTIME / "active"


def active():
    try:
        name = ACTIVE.read_text(encoding="ascii").strip()
    except (FileNotFoundError, UnicodeDecodeError):
        return None
    if name.startswith("env-") and name.isascii() and name.replace("-", "").replace("_", "").isalnum():
        return RUNTIME / name
    return None


def activate(path=None):
    path = path or active()
    if not path:
        raise ImportError("PC runtime unavailable")
    sys.path.insert(0, str(path))
    site.addsitedir(str(path))
