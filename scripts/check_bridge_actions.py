import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent


def read(path):
    return path.read_text(encoding="utf-8")


def dart_actions():
    contracts = ROOT / "lib/core/contracts/bridge_actions.dart"
    if contracts.exists():
        text = read(contracts)
        names = set(re.findall(r"static const String \w+ = '([A-Za-z0-9]+)';", text))
        return names
    text = read(ROOT / "lib/features/bridge/core_bridge.dart")
    names = set(re.findall(r"['\"]action['\"]\s*:\s*['\"]([A-Za-z0-9]+)['\"]", text))
    for block in re.findall(r"static const _\w+Actions = \{(.*?)\};", text, re.S):
        names.update(re.findall(r"'([A-Za-z0-9]+)'", block))
    names.update({"initialize", "setIncognito"})
    return names


def go_actions():
    registry = ROOT / "native/core/action_registry.go"
    if registry.exists():
        text = read(registry)
        names = set(re.findall(r'registerAction\("([A-Za-z0-9]+)"', text))
        return names
    text = read(ROOT / "native/core/app_runtime.go")
    names = set()
    for match in re.finditer(r"case\s+([^:]+):", text):
        names.update(re.findall(r'"([A-Za-z0-9]+)"', match.group(1)))
    names.update({"initialize", "setIncognito"})
    names.discard("soraniAccount")
    return names


def fixture_actions():
    path = ROOT / "test/fixtures/bridge/actions.json"
    if not path.exists():
        return None
    data = json.loads(read(path))
    return set(data.get("actions", {}).keys())


def main():
    dart = dart_actions()
    go = go_actions()
    errors = []
    missing_go = sorted(dart - go)
    if missing_go:
        errors.append("Dart 存在但 Go 未注册: " + ", ".join(missing_go))
    missing_dart = sorted(go - dart)
    if missing_dart:
        errors.append("Go 已注册但 Dart 未声明: " + ", ".join(missing_dart))
    fixture = fixture_actions()
    if fixture is not None:
        missing_fixture = sorted(dart - fixture)
        if missing_fixture:
            errors.append("缺少共享夹具的 action: " + ", ".join(missing_fixture))
        extra_fixture = sorted(fixture - dart)
        if extra_fixture:
            errors.append("夹具中存在未声明的 action: " + ", ".join(extra_fixture))
    if errors:
        for error in errors:
            print(error, file=sys.stderr)
        return 1
    print(f"bridge actions ok: {len(dart)}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
