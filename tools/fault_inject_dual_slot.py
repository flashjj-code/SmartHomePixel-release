"""Exercise the GDScript dual-slot store with real Godot save/load processes.

Each save process writes a phase marker. The harness randomly terminates a
process at a slot, manifest, or pointer phase, starts a fresh Godot load
process, and verifies that the recovered snapshot is the last committed one.
"""
from __future__ import annotations

import argparse
import json
import os
import random
import subprocess
import tempfile
import time
from pathlib import Path


PHASES = ("before_slot", "after_files", "after_manifest", "before_pointer", "after_pointer")


def run_process(godot: Path, project: Path, mode: str, root: Path, outcome: Path, marker: Path, home_id: str, tx: int = 0, wait_for_phase: str | None = None) -> tuple[int, bool, str, str]:
    args = [str(godot), "--headless", "--path", ".", "--script", "res://tools/fault_driver.gd", "--", "--mode", mode, "--root", str(root), "--outcome", str(outcome), "--marker", str(marker), "--home", home_id, "--tx", str(tx)]
    stdout_path = outcome.with_suffix(f".{mode}.stdout.log")
    stderr_path = outcome.with_suffix(f".{mode}.stderr.log")
    with stdout_path.open("w", encoding="utf-8") as stdout_file, stderr_path.open("w", encoding="utf-8") as stderr_file:
        process = subprocess.Popen(args, cwd=str(project), stdout=stdout_file, stderr=stderr_file, text=True, creationflags=getattr(subprocess, "CREATE_NEW_PROCESS_GROUP", 0))
        killed = False
        deadline = time.monotonic() + 10
        while process.poll() is None and time.monotonic() < deadline:
            if wait_for_phase and marker.exists() and marker.read_text(encoding="utf-8") == wait_for_phase:
                process.kill()
                killed = True
                break
            time.sleep(0.01)
        if process.poll() is None:
            process.kill()
            killed = True
        process.wait(timeout=5)
    stdout = stdout_path.read_text(encoding="utf-8") if stdout_path.exists() else ""
    stderr = stderr_path.read_text(encoding="utf-8") if stderr_path.exists() else ""
    return process.returncode, killed, stdout, stderr


def read_outcome(path: Path) -> dict:
    if not path.exists():
        return {}
    try:
        return json.loads(path.read_text(encoding="utf-8"))
    except json.JSONDecodeError:
        return {}


def run(runs: int, godot: Path, project: Path) -> int:
    random.seed(20261220)
    home_id = "home_fault"
    with tempfile.TemporaryDirectory(prefix="smarthome-m1-fault-") as temp:
        root = Path(temp) / "store"
        marker = Path(temp) / "phase.txt"
        outcome = Path(temp) / "outcome.json"
        root.mkdir()
        # Seed one valid committed slot before injecting failures.
        code, killed, stdout, stderr = run_process(godot, project, "save", root, outcome, marker, home_id, 0)
        seed = read_outcome(outcome)
        if killed or code != 0 or not seed.get("ok"):
            print(f"seed failed code={code} killed={killed} stdout={stdout} stderr={stderr}")
            return 1
        known_tx = 0
        kills = 0
        pointer_corruptions = 0
        pointer_repairs = 0
        recoveries = 0
        for tx in range(1, runs + 1):
            marker.unlink(missing_ok=True)
            outcome.unlink(missing_ok=True)
            target = random.choice(PHASES)
            code, killed, _stdout, stderr = run_process(godot, project, "save", root, outcome, marker, home_id, tx, target)
            if killed:
                kills += 1
                if pointer_corruptions == 0 or target in ("after_files", "after_manifest", "before_pointer"):
                    pointer_path = root / "workspace" / "homes" / home_id / "active_pointer.json"
                    pointer_path.write_text(json.dumps({"active_slot": "slot_C", "tx_id": 999}), encoding="utf-8")
                    pointer_corruptions += 1
            save_outcome = read_outcome(outcome)
            if not killed and code == 0 and save_outcome.get("ok"):
                known_tx = tx
            marker.unlink(missing_ok=True)
            outcome.unlink(missing_ok=True)
            load_code, load_killed, load_stdout, load_stderr = run_process(godot, project, "load", root, outcome, marker, home_id)
            loaded = read_outcome(outcome)
            loaded_tx = loaded.get("loaded_map_version")
            if load_killed or load_code != 0 or not loaded.get("ok"):
                print(f"load failed tx={tx} code={load_code} killed={load_killed} stdout={load_stdout} stderr={load_stderr}")
                return 1
            if loaded_tx not in (known_tx, tx):
                print(f"recovered unexpected tx={loaded_tx}, expected {known_tx} or {tx}")
                return 1
            if loaded.get("pointer_active_slot") != loaded.get("active_slot") or int(loaded.get("pointer_tx_id", -1)) != int(loaded.get("loaded_slot_manifest_tx_id", -2)):
                print(f"pointer mismatch tx={tx} loaded={loaded}")
                return 1
            if loaded.get("pointer_repaired"):
                pointer_repairs += 1
            if loaded.get("loaded_undo", {}).get("past", [{}])[0].get("tx") != loaded_tx:
                print(f"undo mismatch tx={tx} loaded={loaded}")
                return 1
            known_tx = int(loaded_tx)
            recoveries += 1
            if stderr:
                print(f"load stderr tx={tx}: {stderr}")
                return 1
        print(f"real Godot dual-slot fault injection: {recoveries}/{runs} recoveries, {kills} forced kills, {pointer_corruptions} pointer corruptions, {pointer_repairs} pointer repairs, last_tx={known_tx}")
        return 0 if recoveries == runs and kills > 0 and pointer_corruptions > 0 and pointer_repairs > 0 else 1


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--runs", type=int, default=50)
    parser.add_argument("--godot", type=Path, default=Path(os.environ.get("GODOT_BIN", "godot")))
    parser.add_argument("--project", type=Path, default=Path(__file__).resolve().parents[1] / "app")
    options = parser.parse_args()
    raise SystemExit(run(options.runs, options.godot, options.project))
