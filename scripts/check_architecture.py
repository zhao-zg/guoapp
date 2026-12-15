#!/usr/bin/env python3
"""检查目录依赖、文件大小预算和功能清单中的路径。"""

from __future__ import annotations

import argparse
import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
BASELINE_PATH = ROOT / 'scripts' / 'architecture_baseline.json'
FEATURE_INVENTORY = ROOT / 'docs' / 'feature-inventory.md'

DART_NEW_FILE_LIMIT = 600
GO_NEW_FILE_LIMIT = 800
DART_GENERATED = {'lib/app_language.dart', 'lib/app_language_en.dart'}

TARGET_ROOTS = (
    'lib/core/',
    'lib/features/',
    'lib/storage/',
)
NEW_LOCATION_ROOTS = TARGET_ROOTS + ('lib/ui/', 'lib/main.dart')

DEPENDENCY_RULES = {
    'lib/core/': ('lib/core/',),
    'lib/storage/': ('lib/core/', 'lib/storage/', 'lib/models.dart', 'lib/app_language.dart'),
    'lib/features/': (
        'lib/core/',
        'lib/storage/',
        'lib/features/',
        'lib/models.dart',
        'lib/app_language.dart',
        'lib/ui/shared/',
    ),
}

IMPORT_RE = re.compile(r"""^\s*import\s+['"]([^'"]+)['"]""", re.MULTILINE)
PART_RE = re.compile(r"""^\s*(?:part|export)\s+['"]([^'"]+)['"]""", re.MULTILINE)
DOC_PATH_RE = re.compile(r'`([^`]+)`')
DOC_ROOTS = (
    'lib/',
    'native/',
    'android/',
    'doc/',
    'docs/',
    'test/',
    'scripts/',
    '.github/',
    'worker/',
    'packages/',
)


def line_count(path: Path) -> int:
    return len(path.read_text(encoding='utf-8').splitlines())


def dart_files() -> list[str]:
    return sorted(
        path.relative_to(ROOT).as_posix()
        for path in (ROOT / 'lib').rglob('*.dart')
        if path.relative_to(ROOT).as_posix() not in DART_GENERATED
    )


def go_files() -> list[str]:
    paths = []
    for path in (ROOT / 'native' / 'core').rglob('*.go'):
        rel = path.relative_to(ROOT).as_posix()
        if rel.endswith('_test.go') or '/bundled/' in rel:
            continue
        paths.append(rel)
    return sorted(paths)


def build_baseline() -> dict:
    return {
        'dart': {rel: line_count(ROOT / rel) for rel in dart_files()},
        'go': {rel: line_count(ROOT / rel) for rel in go_files()},
        'legacy_dart': sorted(
            path.relative_to(ROOT).as_posix()
            for path in (ROOT / 'lib').glob('*.dart')
        ),
    }


def resolve_import(source: str, target: str) -> str | None:
    if target.startswith('dart:') or target.startswith('package:') and not target.startswith('package:buliao_app/'):
        return None
    if target.startswith('package:buliao_app/'):
        return 'lib/' + target.removeprefix('package:buliao_app/')
    if target.startswith('dart:'):
        return None
    if target.startswith('package:'):
        return None
    base = (ROOT / source).parent
    return (base / target).resolve().relative_to(ROOT).as_posix()


def check_dependencies(errors: list[str]) -> None:
    for rel in dart_files():
        rules = None
        for prefix, allowed in DEPENDENCY_RULES.items():
            if rel.startswith(prefix):
                rules = allowed
                break
        if rules is None:
            continue
        text = (ROOT / rel).read_text(encoding='utf-8')
        imports = [m.group(1) for m in IMPORT_RE.finditer(text)]
        imports += [m.group(1) for m in PART_RE.finditer(text)]
        for target in imports:
            resolved = resolve_import(rel, target)
            if resolved is None or not resolved.startswith('lib/'):
                continue
            if not resolved.startswith(rules):
                errors.append(
                    f'{rel}: 禁止依赖 {resolved}（允许的前缀：{", ".join(rules)}）'
                )


def check_sizes(baseline: dict, errors: list[str]) -> None:
    checks = (
        ('dart', dart_files, baseline.get('dart', {}), DART_NEW_FILE_LIMIT),
        ('go', go_files, baseline.get('go', {}), GO_NEW_FILE_LIMIT),
    )
    for kind, files_fn, recorded, new_limit in checks:
        current = {rel: line_count(ROOT / rel) for rel in files_fn()}
        for rel, lines in current.items():
            limit = recorded.get(rel, new_limit)
            if lines > limit:
                errors.append(
                    f'{rel}: {lines} 行，超过预算 {limit} 行（拆小文件后请更新基线）'
                )


def check_legacy_locations(baseline: dict, errors: list[str]) -> None:
    known = set(baseline.get('legacy_dart', []))
    for path in sorted((ROOT / 'lib').glob('*.dart')):
        rel = path.relative_to(ROOT).as_posix()
        if rel not in known and not rel.startswith('lib/main.dart'):
            errors.append(f'{rel}: 新逻辑文件请放到 lib/core、lib/features 或 lib/storage')
    for path in sorted((ROOT / 'lib').rglob('*.dart')):
        rel = path.relative_to(ROOT).as_posix()
        if rel.startswith('lib/ui/'):
            continue
        if any(rel.startswith(prefix) for prefix in TARGET_ROOTS):
            continue
        if '/' not in rel.removeprefix('lib/'):
            continue
        errors.append(f'{rel}: 不在目标目录或既有 lib/ui 下')


def check_feature_inventory(errors: list[str]) -> None:
    if not FEATURE_INVENTORY.exists():
        errors.append(f'{FEATURE_INVENTORY.relative_to(ROOT)}: 文件不存在')
        return
    text = FEATURE_INVENTORY.read_text(encoding='utf-8')
    for token in sorted(set(DOC_PATH_RE.findall(text))):
        if not token.startswith(DOC_ROOTS):
            continue
        if any(char in token for char in ('*', ' ', '...', '`')):
            continue
        if not (ROOT / token).exists():
            errors.append(f'docs/feature-inventory.md: 路径不存在 {token}')


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument('--update-baseline', action='store_true')
    args = parser.parse_args()

    if args.update_baseline:
        BASELINE_PATH.write_text(
            json.dumps(build_baseline(), ensure_ascii=False, indent=2, sort_keys=True) + '\n',
            encoding='utf-8',
        )
        print(f'已更新 {BASELINE_PATH.relative_to(ROOT)}')
        return 0

    if not BASELINE_PATH.exists():
        print(f'缺少基线文件 {BASELINE_PATH.relative_to(ROOT)}，先运行 --update-baseline', file=sys.stderr)
        return 1
    baseline = json.loads(BASELINE_PATH.read_text(encoding='utf-8'))
    errors: list[str] = []
    check_dependencies(errors)
    check_sizes(baseline, errors)
    check_legacy_locations(baseline, errors)
    check_feature_inventory(errors)
    if errors:
        print('\n'.join(errors), file=sys.stderr)
        print(f'架构检查失败：{len(errors)} 项', file=sys.stderr)
        return 1
    print('架构检查通过')
    return 0


if __name__ == '__main__':
    raise SystemExit(main())
