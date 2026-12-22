"""Prepare a complete, verified Windows runtime without changing system Python."""
import hashlib
import importlib.metadata
import msvcrt
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import sysconfig
import time

from pc_runtime import ACTIVE, RUNTIME, activate, active

LOCK = Path(__file__).with_name("pc_requirements.txt")
WHEELS = RUNTIME / "wheels"


def validate(path):
    packages = {d.name.lower(): d for d in importlib.metadata.distributions(path=[str(path)])}
    for line in LOCK.read_text().splitlines():
        name, version = line.split()[0].split("==")
        dist = packages.get(name.lower())
        if not dist or dist.version != version or not dist.files:
            return False
        for entry in dist.files:
            if ".." in entry.parts or entry.suffix == ".pyc":
                continue
            file = entry.locate()
            if not file.is_file() or (entry.size is not None and file.stat().st_size != entry.size):
                return False
    activate(path)
    import win32cred
    from cryptography import x509
    from cryptography.hazmat.primitives.asymmetric import ec
    import qrcode
    from PIL import Image, PngImagePlugin
    from zeroconf import ServiceInfo, Zeroconf
    return True


def verified(path):
    return path and path.is_dir() and subprocess.run(
        [sys.executable, "-S", __file__, "--validate", str(path)],
        stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
    ).returncode == 0


def pip(command, *args):
    subprocess.run([
        sys.executable, "-m", "pip", "--isolated", command,
        "--disable-pip-version-check", "--no-input", "--only-binary=:all:",
        "--require-hashes", "--cache-dir", str(RUNTIME / "cache"),
        "--timeout", "25", "--retries", "2", *args,
    ], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, check=True)


def download():
    WHEELS.mkdir(exist_ok=True)
    # Commit one verified wheel at a time. A killed download cannot poison retries.
    hashes = {hashlib.sha256(p.read_bytes()).hexdigest() for p in WHEELS.glob("*.whl")}
    for line in LOCK.read_text().splitlines():
        allowed = {s.split(":")[-1] for s in line.split()[1:]}
        if allowed.intersection(hashes):
            continue
        with tempfile.TemporaryDirectory(dir=RUNTIME) as tmp:
            req = Path(tmp) / "wheel.txt"
            req.write_text(line + "\n", encoding="ascii")
            pip("download", "--no-deps", "--dest", tmp, "-r", str(req))
            wheel, = Path(tmp).glob("*.whl")
            wheel.replace(WHEELS / wheel.name)


def install():
    if verified(active()):
        return "ok"
    try:
        download()
    except subprocess.CalledProcessError:
        return "download"
    # The generation remains private until the pointer is atomically replaced.
    stage = Path(tempfile.mkdtemp(prefix="env-", dir=RUNTIME))
    pip("install", "--no-index", "--find-links", str(WHEELS), "--target", str(stage),
        "-r", str(LOCK))
    if not verified(stage):
        return "invalid"
    pointer = stage / "pointer"
    pointer.write_text(stage.name, encoding="ascii")
    os.replace(pointer, ACTIVE)
    return "ok"


def prepare(check=False):
    if (sys.implementation.name != "cpython" or sys.version_info[:2] not in ((3, 12), (3, 13), (3, 14))
            or sysconfig.get_platform() != "win-amd64" or sysconfig.get_config_var("Py_GIL_DISABLED")):
        return "unsupported"
    if check:
        return "ok" if verified(active()) else "missing"
    RUNTIME.mkdir(parents=True, exist_ok=True)
    with (RUNTIME / "install.lock").open("a+b") as lock:
        while True:
            try:
                msvcrt.locking(lock.fileno(), msvcrt.LK_NBLCK, 1)
                break
            except PermissionError:
                time.sleep(0.5)
        return install()


if __name__ == "__main__":
    if sys.argv[1:2] == ["--validate"]:
        sys.exit(0 if validate(Path(sys.argv[2])) else 1)
    try:
        print(prepare("--check" in sys.argv), flush=True)
    except subprocess.CalledProcessError:
        print("install", flush=True)
    except OSError:
        print("storage", flush=True)
