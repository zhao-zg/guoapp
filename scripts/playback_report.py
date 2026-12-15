#!/usr/bin/env python3
"""Summarize playback performance events from app.log or Diary text exports."""

import argparse
import json
import math
import re
import sys
from collections import defaultdict
from pathlib import Path

PAIR = re.compile(r"([A-Za-z_][A-Za-z0-9_]*)=([^\s]+)")
SKIP_KEYS = {"phase", "reason", "function", "strategy", "status", "kind", "local"}
NUMERIC = re.compile(r"^-?\d+(?:\.\d+)?$")


def parse_message(message):
    return dict(PAIR.findall(message))


def add_event(groups, group, message):
    fields = parse_message(message)
    group = fields.get("phase") or fields.get("reason") or group
    metrics = groups[group]
    for key, value in fields.items():
        if key in SKIP_KEYS or not NUMERIC.match(value):
            continue
        metrics[key].append(float(value))


def read_lines(paths):
    for path in paths:
        if path == "-":
            yield from sys.stdin.read().splitlines()
        else:
            yield from Path(path).read_text(encoding="utf-8", errors="replace").splitlines()


def collect(paths):
    groups = defaultdict(lambda: defaultdict(list))
    for line in read_lines(paths):
        stripped = line.strip()
        if not stripped:
            continue
        message = None
        group = "session"
        try:
            event = json.loads(stripped)
        except ValueError:
            event = None
        if isinstance(event, dict):
            name = event.get("event") or ""
            text = str(event.get("message") or "")
            if name == "playback.perf":
                message = text
            elif name == "video.decoder" and text.startswith("perf "):
                message = text
        else:
            if " [Perf] " in line:
                message = line.split(" [Perf] ", 1)[1]
            elif "[Video] perf " in line:
                message = line.split("[Video] ", 1)[1][len("perf "):]
        if message is not None:
            add_event(groups, group, message)
    return groups


def percentile(values, fraction):
    ordered = sorted(values)
    index = min(len(ordered) - 1, max(0, math.ceil(fraction * len(ordered)) - 1))
    return ordered[index]


def number(value):
    if float(value).is_integer():
        return str(int(value))
    return f"{value:.1f}"


def report(groups):
    rows = []
    for group in sorted(groups):
        for key in sorted(groups[group]):
            values = groups[group][key]
            rows.append(
                (
                    group,
                    key,
                    len(values),
                    percentile(values, 0.5),
                    percentile(values, 0.9),
                    max(values),
                    sum(values) / len(values),
                )
            )
    if not rows:
        print("no playback perf events found")
        return
    print("group | metric | n | p50 | p90 | max | avg")
    print("--- | --- | ---: | ---: | ---: | ---: | ---:")
    for group, key, count, p50, p90, maximum, average in rows:
        print(
            f"{group} | {key} | {count} | {number(p50)} | {number(p90)} | "
            f"{number(maximum)} | {number(average)}"
        )


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("logs", nargs="*", default=["-"], help="app.log or Diary text files; '-' reads stdin")
    parser.add_argument("--json", action="store_true", help="emit JSON instead of a table")
    args = parser.parse_args()
    groups = collect(args.logs)
    if args.json:
        payload = {
            group: {
                key: {
                    "count": len(values),
                    "p50": percentile(values, 0.5),
                    "p90": percentile(values, 0.9),
                    "max": max(values),
                    "avg": sum(values) / len(values),
                }
                for key, values in metrics.items()
            }
            for group, metrics in sorted(groups.items())
        }
        print(json.dumps(payload, ensure_ascii=False, indent=2))
    else:
        report(groups)


if __name__ == "__main__":
    main()
