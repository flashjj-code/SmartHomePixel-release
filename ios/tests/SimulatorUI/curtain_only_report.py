"""Fail closed on a single curtain test and its four xcresult attachments."""
import json
import re
import shutil
import sys
from pathlib import Path
from urllib.parse import urlsplit, unquote

CASE = "testOwnerCurtainDragAcrossOrientations"
SELECTOR = "MijiaUITests/MijiaUITests/" + CASE
SHOTS = {f"i1-owner-curtain-{orientation}-{edge}" for orientation in ("portrait", "landscape") for edge in ("before", "after")}


def validate_tree(tree):
    # xcresulttool's test tree is deliberately rejected if its shape is unknown.
    if not isinstance(tree, dict) or not isinstance(tree.get("testNodes"), list) or not tree["testNodes"]:
        raise ValueError("missing test tree")
    cases = []

    def walk(node):
        if not isinstance(node, dict) or not isinstance(node.get("nodeType"), str):
            raise ValueError("invalid test node")
        children = node.get("children", [])
        if not isinstance(children, list):
            raise ValueError("invalid test children")
        if node["nodeType"] == "Test Case":
            if children:
                raise ValueError("unexpected case children")
            cases.append(node)
        else:
            if node["nodeType"] not in {"Test Plan", "UI test bundle", "Unit test bundle", "Test Suite"}:
                raise ValueError("unexpected test group")
            if not children:
                raise ValueError("empty test group")
            for child in children:
                walk(child)

    for node in tree["testNodes"]:
        walk(node)
    if len(cases) != 1 or cases[0].get("nodeIdentifier") not in {"MijiaUITests/" + CASE, "MijiaUITests/" + CASE + "()"} or cases[0].get("result") != "Passed":
        raise ValueError("expected exactly one passed curtain execution")
    url = cases[0].get("nodeIdentifierURL")
    if not isinstance(url, str):
        raise ValueError("missing test identifier URL")
    parsed = urlsplit(url)
    parts = [unquote(x) for x in parsed.path.strip("/").split("/")]
    if parsed.scheme != "test" or parsed.netloc != "com.apple.xcode" or parsed.query or parsed.fragment or len(parts) != 4 or not parts[0] or parts[1:3] != ["MijiaUITests", "MijiaUITests"] or parts[3] not in {CASE, CASE + "()"}:
        raise ValueError("wrong test identifier URL")
    return cases[0]


def validate_run(summary, tree, details):
    case = validate_tree(tree)
    counts = {"passedTests": 1, "failedTests": 0, "skippedTests": 0, "expectedFailures": 0}
    if not isinstance(summary, dict) or summary.get("result") != "Passed" or type(summary.get("totalTestCount")) is not int or summary["totalTestCount"] != 1 or any(type(summary.get(k)) is not int or summary[k] != v for k, v in counts.items()):
        raise ValueError("invalid summary counts")
    configs = summary.get("devicesAndConfigurations")
    if not isinstance(configs, list) or len(configs) != 1 or not isinstance(configs[0], dict) or any(type(configs[0].get(k)) is not int or configs[0][k] != v for k, v in counts.items()):
        raise ValueError("expected one passing destination and configuration")
    device = configs[0].get("device")
    config = configs[0].get("testPlanConfiguration")
    if not isinstance(device, dict) or not isinstance(device.get("deviceId"), str) or not device["deviceId"] or not isinstance(config, dict) or not isinstance(config.get("configurationId"), str) or not config["configurationId"]:
        raise ValueError("missing destination or configuration")
    if not isinstance(details, dict) or details.get("testIdentifierURL") != case["nodeIdentifierURL"] or details.get("testIdentifier") != case["nodeIdentifier"] or details.get("testResult") != "Passed":
        raise ValueError("test details do not match")
    devices, plans, runs = details.get("devices"), details.get("testPlanConfigurations"), details.get("testRuns")
    if not isinstance(devices, list) or len(devices) != 1 or not isinstance(devices[0], dict) or devices[0].get("deviceId") != device["deviceId"]:
        raise ValueError("test details destination mismatch")
    if not isinstance(plans, list) or len(plans) != 1 or not isinstance(plans[0], dict) or plans[0].get("configurationId") != config["configurationId"]:
        raise ValueError("test details configuration mismatch")
    if not isinstance(runs, list) or len(runs) != 1 or not isinstance(runs[0], dict):
        raise ValueError("invalid run tree")
    run_device = runs[0]
    if run_device.get("nodeType") != "Device" or run_device.get("deviceId") != device["deviceId"] or run_device.get("result", "Passed") != "Passed":
        raise ValueError("invalid run device")
    children = run_device.get("children")
    if not isinstance(children, list) or len(children) != 1 or not isinstance(children[0], dict):
        raise ValueError("invalid run configurations")
    plan = children[0]
    if plan.get("nodeType") != "Test Plan Configuration" or plan.get("nodeIdentifier") != config["configurationId"] or plan.get("result", "Passed") != "Passed":
        raise ValueError("invalid run configuration")
    children = plan.get("children")
    if not isinstance(children, list) or len(children) != 1 or not isinstance(children[0], dict) or children[0].get("nodeType") != "Test Case Run" or children[0].get("result", "Passed") != "Passed":
        raise ValueError("expected one run without repetitions")
    run_name = children[0].get("name")
    if run_name not in {CASE, CASE + "()", "MijiaUITests/" + CASE, "MijiaUITests/" + CASE + "()", "MijiaUITests." + CASE, "MijiaUITests." + CASE + "()", "-[MijiaUITests.MijiaUITests " + CASE + "]"}:
        raise ValueError("test run identity mismatch")
    if ("nodeIdentifier" in children[0] and children[0]["nodeIdentifier"] != case["nodeIdentifier"]) or ("nodeIdentifierURL" in children[0] and children[0]["nodeIdentifierURL"] != case["nodeIdentifierURL"]):
        raise ValueError("test run identity mismatch")
    def no_repetition(node):
        if not isinstance(node, dict) or not isinstance(node.get("nodeType"), str) or node["nodeType"] in {"Repetition", "Device", "Test Plan Configuration", "Test Case Run"}:
            raise ValueError("unexpected nested run or repetition")
        child_nodes = node.get("children", [])
        if not isinstance(child_nodes, list):
            raise ValueError("invalid run children")
        for child in child_nodes:
            no_repetition(child)
    descendants = children[0].get("children", [])
    if not isinstance(descendants, list):
        raise ValueError("invalid run children")
    for child in descendants:
        no_repetition(child)


def validate_runner_log(path):
    pattern = re.compile(r"^\s*Test Case ['\"]([^'\"]+)['\"] (started\.|passed(?: \([0-9]+(?:\.[0-9]+)? seconds\))?\.|failed(?: \([0-9]+(?:\.[0-9]+)? seconds\))?\.|skipped\.)\s*$")
    identities = {"-[MijiaUITests.MijiaUITests " + CASE + "]",
                  "MijiaUITests." + CASE, "MijiaUITests." + CASE + "()",
                  "MijiaUITests/" + CASE, "MijiaUITests/" + CASE + "()"}
    records = []
    for line in path.read_text(encoding="utf-8", errors="replace").splitlines():
        match = pattern.fullmatch(line)
        if match:
            records.append((match.group(1), match.group(2).split(" ", 1)[0].rstrip(".")))
    if len(records) != 2 or any(identity not in identities for identity, _ in records) or [status for _, status in records] != ["started", "passed"] or records[0][0] != records[1][0]:
        raise ValueError("runner execution identity mismatch")


def main():
    if len(sys.argv) == 3 and sys.argv[1] == "--test-id":
        print(validate_tree(json.loads(Path(sys.argv[2]).read_text(encoding="utf-8")))["nodeIdentifierURL"])
        return
    if len(sys.argv) != 5 or int(sys.argv[3]) != 0:
        raise ValueError("successful XCTest and explicit test tree required")
    source, destination, tree = Path(sys.argv[1]), Path(sys.argv[2]), Path(sys.argv[4])
    root = destination.parent
    validate_run(json.loads((root / "test-summary.json").read_text(encoding="utf-8")), json.loads(tree.read_text(encoding="utf-8")), json.loads((root / "test-details.json").read_text(encoding="utf-8")))
    validate_runner_log(root / "xcode-test.log")
    manifest = json.loads((source / "manifest.json").read_text(encoding="utf-8"))
    if not isinstance(manifest, list) or len(manifest) != 1:
        raise ValueError("unexpected attachment groups")
    group = manifest[0]
    if not isinstance(group, dict) or group.get("testIdentifier") not in {CASE, CASE + "()", "MijiaUITests/" + CASE, "MijiaUITests/" + CASE + "()", SELECTOR, SELECTOR + "()"} or not isinstance(group.get("attachments"), list):
        raise ValueError("unexpected attachment owner")
    shots = {}
    exports = set()
    for item in group["attachments"]:
        if not isinstance(item, dict):
            raise ValueError("invalid attachment")
        name = item.get("suggestedHumanReadableName", "")
        exported = item.get("exportedFileName", "")
        if not isinstance(name, str) or not isinstance(exported, str):
            raise ValueError("invalid attachment name")
        base = Path(name).stem.split("_", 1)[0]
        if base not in SHOTS:
            continue
        if base in shots or Path(exported).name != exported or not exported.endswith(".png") or exported in exports or item.get("isAssociatedWithFailure") is not False:
            raise ValueError("duplicate or invalid curtain image")
        path = source / exported
        if path.is_symlink() or not path.is_file():
            raise ValueError("missing curtain image")
        exports.add(exported)
        shots[base] = path
    if set(shots) != SHOTS:
        raise ValueError("missing curtain image")
    if len({path.read_bytes() for path in shots.values()}) != len(SHOTS):
        raise ValueError("duplicate curtain image contents")
    root = destination.parent
    folders = {name: root / name for name in ("screenshots", "evidence", "supplemental", "scroll", "review", "controls")}
    for folder in folders.values():
        folder.mkdir(parents=True, exist_ok=True)
    summary = root / "curtain-summary.jsonl"
    if not summary.is_file() or summary.is_symlink():
        raise ValueError("missing curtain summary")
    shutil.copyfile(summary, folders["evidence"] / summary.name)
    names = []
    for base, path in sorted(shots.items()):
        name = base + ".png"
        shutil.copyfile(path, folders["controls"] / name)
        names.append(name)
    for name, folder in folders.items():
        index = names if name == "controls" else [summary.name] if name == "evidence" else []
        (folder / "index.json").write_text(json.dumps(index), encoding="utf-8")


if __name__ == "__main__":
    main()
