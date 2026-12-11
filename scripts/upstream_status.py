import argparse
import subprocess
import sys
from datetime import datetime, timezone
from pathlib import Path

GROUPS = {
    'feat': 'feat',
    'fix': 'fix',
    'perf': 'perf',
    'refactor': 'refactor',
    'docs': 'docs',
    'ci': 'ci',
    'chore': 'chore',
    'test': 'test',
}
OTHER_GROUP = 'other'
STATUS_SAME = '已一致'
STATUS_PARTIAL = '需核对'
STATUS_MISSING = '未包含'
DIFF_LIMIT = 40


def git(*args, check=True):
    result = subprocess.run(
        ['git', *args],
        capture_output=True,
        text=True,
        encoding='utf-8',
        errors='replace',
    )
    if check and result.returncode != 0:
        raise RuntimeError(f'git {" ".join(args)} 失败：{result.stderr.strip()}')
    return result


def rev_parse(rev):
    result = git('rev-parse', '--verify', '--quiet', rev, check=False)
    return result.stdout.strip() if result.returncode == 0 else ''


def short(rev):
    return rev_parse(rev)[:7] or rev


def commit_log(upstream, skip, limit):
    fmt = '%H%x1f%h%x1f%ad%x1f%s'
    args = ['log', f'--max-count={limit}', f'--format={fmt}', '--date=short', upstream]
    if skip:
        args.insert(2, f'^{skip}')
    out = git(*args).stdout.strip()
    rows = []
    for line in out.splitlines():
        if not line.strip():
            continue
        sha, abbrev, date, subject = line.split('\x1f', 3)
        rows.append({'sha': sha, 'short': abbrev, 'date': date, 'subject': subject})
    return rows


def is_merge(sha):
    return len(git('rev-list', '--parents', '-n', '1', sha).stdout.split()) > 2


def changed_files(sha):
    out = git('show', '--name-only', '--pretty=format:', sha).stdout
    return [line.strip() for line in out.splitlines() if line.strip()]


def existing_objects(lines):
    if not lines:
        return set()
    result = subprocess.run(
        ['git', 'cat-file', '--batch-check'],
        input='\n'.join(lines) + '\n',
        capture_output=True,
        text=True,
        encoding='utf-8',
        errors='replace',
    )
    found = set()
    for row in result.stdout.splitlines():
        parts = row.split(' ')
        if len(parts) >= 2 and parts[1] != 'missing':
            found.add(parts[0])
    return found


def differing_paths(rev, head, paths):
    if not paths:
        return set()
    result = git('diff', '--name-only', rev, head, '--', *paths, check=False)
    return {line.strip() for line in result.stdout.splitlines() if line.strip()}


def classify(head, sha):
    files = changed_files(sha)
    if not files:
        return STATUS_PARTIAL, {'same': 0, 'diff': 0, 'missing': 0, 'deleted': 0, 'extra': 0}, 0
    upstream_have = existing_objects([f'{sha}:{path}' for path in files])
    local_have = existing_objects([f'{head}:{path}' for path in files])
    changed = differing_paths(sha, head, files)
    counts = {'same': 0, 'diff': 0, 'missing': 0, 'deleted': 0, 'extra': 0}
    for path in files:
        in_upstream = f'{sha}:{path}' in upstream_have
        in_local = f'{head}:{path}' in local_have
        if in_upstream and not in_local:
            counts['missing'] += 1
        elif not in_upstream and not in_local:
            counts['deleted'] += 1
        elif not in_upstream and in_local:
            counts['extra'] += 1
        elif path in changed:
            counts['diff'] += 1
        else:
            counts['same'] += 1
    if counts['same'] == len(files):
        status = STATUS_SAME
    elif counts['same'] == 0 and counts['diff'] == 0:
        status = STATUS_MISSING
    else:
        status = STATUS_PARTIAL
    return status, counts, len(files)


def group_of(subject):
    if ':' not in subject:
        return OTHER_GROUP
    prefix = subject.split(':', 1)[0].strip().lower()
    if '(' in prefix:
        prefix = prefix.split('(', 1)[0].strip()
    return GROUPS.get(prefix, OTHER_GROUP)


def diff_rows(upstream, head, skip_path):
    out = git('diff', '--numstat', upstream, head).stdout
    rows = []
    for line in out.splitlines():
        parts = line.split('\t')
        if len(parts) != 3:
            continue
        added, removed, path = parts
        if path == skip_path:
            continue
        if added == '-' or removed == '-':
            rows.append({'path': path, 'added': 0, 'removed': 0, 'binary': True})
            continue
        rows.append({
            'path': path,
            'added': int(added),
            'removed': int(removed),
            'binary': False,
        })
    rows.sort(key=lambda row: (row['added'] + row['removed']), reverse=True)
    return rows


def build_report(upstream, head, limit, skip_path=''):
    pending = commit_log(upstream, head, limit)
    history = [row for row in commit_log(upstream, None, limit) if not is_merge(row['sha'])]
    for row in history:
        row['status'], row['counts'], row['total'] = classify(head, row['sha'])
    rows = diff_rows(upstream, head, skip_path)
    added = sum(row['added'] for row in rows)
    removed = sum(row['removed'] for row in rows)

    lines = [
        '# 上游同步状态',
        '',
        f'上游：`{upstream}`（{short(upstream)}）　比对基准：`main`',
        '',
        f'生成时间：{datetime.now(timezone.utc).strftime("%Y-%m-%d %H:%M UTC")}',
        '',
        '重新生成：`python scripts/upstream_status.py`（需要先 `git fetch upstream`）',
        '',
    ]

    lines.extend([f'## 待合入：{len(pending)} 条', ''])
    if pending:
        lines.extend([
            '| 提交 | 日期 | 说明 |',
            '| --- | --- | --- |',
        ])
        for row in pending:
            lines.append(f'| `{row["short"]}` | {row["date"]} | {row["subject"]} |')
    else:
        lines.append('上游没有新提交，本仓库已包含 `upstream/main` 的全部内容。')
    lines.append('')

    lines.extend([
        f'## 自有差异：{len(rows)} 个文件，+{added} / -{removed} 行',
        '',
        '这些文件相对上游被我们改过，**下一次同步的冲突面就是它们**。',
        '',
        '| 文件 | + | − |',
        '| --- | --- | --- |',
    ])
    for row in rows[:DIFF_LIMIT]:
        change = '二进制' if row['binary'] else ''
        lines.append(f'| `{row["path"]}` | {change or row["added"]} | {change or row["removed"]} |')
    if len(rows) > DIFF_LIMIT:
        lines.append(f'| …… 其余 {len(rows) - DIFF_LIMIT} 个文件省略 | | |')
    lines.append('')

    groups = {}
    for row in history:
        groups.setdefault(group_of(row['subject']), []).append(row)
    order = [name for name in GROUPS.values() if name in groups]
    if OTHER_GROUP in groups:
        order.append(OTHER_GROUP)

    lines.extend([
        '## 上游历史比对',
        '',
        f'- **{STATUS_SAME}**：这条提交改到的文件，本仓库内容与上游改完后完全相同。',
        f'- **{STATUS_PARTIAL}**：部分文件相同、部分不同，我们改过或只吸收了一部分。',
        f'- **{STATUS_MISSING}**：改到的文件我们全都没有或全都不同，需要逐条看是否值得移植。',
        '',
        '> 这是内容比对，不是语义判断。我们的自有提交也会让旧的上游提交显示「需核对」。',
        '',
    ])

    for name in order:
        entries = groups[name]
        same = sum(1 for entry in entries if entry['status'] == STATUS_SAME)
        partial = sum(1 for entry in entries if entry['status'] == STATUS_PARTIAL)
        missing = sum(1 for entry in entries if entry['status'] == STATUS_MISSING)
        lines.extend([
            f'### {name}（{same} 已一致 / {partial} 需核对 / {missing} 未包含）',
            '',
            '| 提交 | 说明 | 状态 | 文件 | 相同/不同/缺失 |',
            '| --- | --- | --- | --- | --- |',
        ])
        for entry in entries:
            counts = entry['counts']
            detail = (
                f'{counts["same"]}/{counts["diff"]}/{counts["missing"]}'
                if entry['total'] else '—'
            )
            lines.append(
                f'| `{entry["short"]}` | {entry["subject"]} | {entry["status"]} | '
                f'{entry["total"]} | {detail} |'
            )
        lines.append('')

    return '\n'.join(lines).rstrip() + '\n'


VOLATILE_PREFIXES = ('上游：', '生成时间：')


def comparable(text):
    return '\n'.join(
        line for line in text.splitlines()
        if not line.startswith(VOLATILE_PREFIXES)
    )


def main():
    parser = argparse.ArgumentParser(description='生成上游同步状态报告')
    parser.add_argument('--upstream', default='upstream/main')
    parser.add_argument('--head', default='HEAD')
    parser.add_argument('--limit', type=int, default=40)
    parser.add_argument('--output', default='docs/upstream-status.md')
    parser.add_argument('--check', action='store_true')
    args = parser.parse_args()

    head = rev_parse(args.head)
    if not head:
        print(f'找不到基准提交 {args.head}', file=sys.stderr)
        return 2
    if not rev_parse(args.upstream):
        print(f'找不到上游分支 {args.upstream}，先执行 git fetch upstream', file=sys.stderr)
        return 2

    report = build_report(
        args.upstream, head, args.limit, Path(args.output).as_posix(),
    )
    target = Path(args.output)
    if args.check:
        current = target.read_text(encoding='utf-8') if target.exists() else ''
        if comparable(current) != comparable(report):
            print(f'{target} 与仓库现状不一致，请重新生成', file=sys.stderr)
            return 1
        return 0
    target.parent.mkdir(parents=True, exist_ok=True)
    target.write_text(report, encoding='utf-8', newline='\n')
    print(f'已写入 {target}')
    return 0


if __name__ == '__main__':
    sys.exit(main())
