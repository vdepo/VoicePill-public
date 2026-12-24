#!/usr/bin/env python3
"""Compare paired VoicePill dictation runs from two JSONL files."""

import argparse
from collections import Counter
from dataclasses import dataclass
import json
from pathlib import Path
from statistics import median
import sys


NANOSECONDS_PER_MS = 1_000_000
FINAL_SAMPLE_SIZE = 30
CORE_EVENTS = {"stopIntent", "rawReady", "formatted"}


@dataclass(frozen=True)
class Metric:
    start: str
    end: str
    required: bool = False
    absolute_only: bool = False


METRICS = (
    Metric("startIntent", "firstPCM"),
    Metric("stopIntent", "rawReady", required=True),
    Metric("stopIntent", "firstEvent"),
    Metric("stopIntent", "firstVisible"),
    Metric("decodeBegin", "decodeEnd"),
    Metric("lockRequested", "lockAcquired", absolute_only=True),
    Metric("rawReady", "formatted", required=True, absolute_only=True),
    Metric("formatted", "firstEvent", absolute_only=True),
    Metric("stopIntent", "completeVisible"),
    Metric("stopIntent", "idle"),
)


@dataclass(frozen=True)
class Attempt:
    status: str
    events: dict[str, int]
    quality: str


def read_attempts(path):
    groups = {}
    seen_ids = set()
    with path.open(encoding="utf-8") as source:
        for line_number, line in enumerate(source, start=1):
            try:
                row = json.loads(line)
                if not isinstance(row, dict):
                    raise ValueError("expected an object")
                for field in ("id", "scenario", "mode", "fixture", "status"):
                    if not isinstance(row.get(field), str) or not row[field]:
                        raise ValueError(f"{field} must be a nonempty string")
                events = row.get("events")
                if not isinstance(events, dict) or any(
                    type(value) is not int or value < 0 for value in events.values()
                ):
                    raise ValueError("events must contain nonnegative integer timestamps")
                quality = row.get("quality")
                if not isinstance(quality, str) or (row["status"] == "ok" and not quality):
                    raise ValueError("quality must be a string and nonempty for successful attempts")
                identity = row["id"]
                if identity in seen_ids:
                    raise ValueError("duplicate attempt id")
                seen_ids.add(identity)
                group = (row["scenario"], row["mode"], row["fixture"])
                groups.setdefault(group, {})[identity] = Attempt(row["status"], events, quality)
            except json.JSONDecodeError as error:
                raise ValueError(f"{path}:{line_number}: invalid JSON ({error.msg})") from error
            except ValueError as error:
                raise ValueError(f"{path}:{line_number}: {error}") from error
    return groups


def p95(values):
    rank = (95 * len(values) + 99) // 100
    return sorted(values)[rank - 1]


def report_stat(name, baseline, candidate, ms_limit, percent_limit, absolute_only):
    delta = candidate - baseline
    percent = f"{100 * delta / baseline:+.2f}%" if baseline else "n/a"
    exceeds = delta > ms_limit * NANOSECONDS_PER_MS or (
        not absolute_only and baseline > 0 and 100 * delta > percent_limit * baseline
    )
    suffix = " [threshold exceeded]" if exceeds else ""
    print(
        f"    {name} {baseline / NANOSECONDS_PER_MS:.3f} -> "
        f"{candidate / NANOSECONDS_PER_MS:.3f} ms "
        f"({delta / NANOSECONDS_PER_MS:+.3f} ms, {percent}){suffix}"
    )
    return exceeds


def durations(attempts, metric):
    values = []
    reversed_events = 0
    for attempt in attempts:
        if metric.start in attempt.events and metric.end in attempt.events:
            elapsed = attempt.events[metric.end] - attempt.events[metric.start]
            if elapsed < 0:
                reversed_events += 1
            else:
                values.append(elapsed)
    return values, reversed_events


def compare_group(baseline, candidate, minimum):
    before_status = Counter(attempt.status for attempt in baseline.values())
    after_status = Counter(attempt.status for attempt in candidate.values())
    print(f"  attempts {len(baseline)} -> {len(candidate)}")
    for status in sorted(before_status.keys() | after_status.keys()):
        print(f"  status {json.dumps(status)} {before_status[status]} -> {after_status[status]}")
    pairs = [(baseline[key], candidate[key]) for key in baseline.keys() & candidate.keys()]
    unpaired_before = len(baseline) - len(pairs)
    unpaired_after = len(candidate) - len(pairs)
    insufficient = bool(unpaired_before or unpaired_after)
    if insufficient:
        print(f"  unmatched attempt IDs: baseline {unpaired_before}, candidate {unpaired_after}")

    changed_status = sum(before.status != after.status for before, after in pairs)
    successful = [(before, after) for before, after in pairs if before.status == after.status == "ok"]
    changed_quality = sum(
        before.quality != after.quality for before, after in pairs if before.status == after.status
    )
    if changed_status or changed_quality:
        print(f"  changed statuses {changed_status}, changed quality digests {changed_quality}")
    regression = bool(changed_status or changed_quality)

    print(f"  paired successes {len(successful)} (minimum {minimum})")
    insufficient |= len(successful) < minimum
    before_successes = [before for before, _ in successful]
    after_successes = [after for _, after in successful]
    observed_events = {event for pair in successful for attempt in pair for event in attempt.events}
    unobserved = []
    for metric in METRICS:
        name = f"{metric.end} - {metric.start}"
        # A core marker alone cannot establish that an optional stage was used.
        markers = {metric.start, metric.end} - CORE_EVENTS
        if not metric.required and not markers.intersection(observed_events):
            unobserved.append(name)
            continue
        before_values, before_reversed = durations(before_successes, metric)
        after_values, after_reversed = durations(after_successes, metric)
        print(f"  {name}: valid {len(before_values)} -> {len(after_values)}")
        incomplete_before = len(successful) - len(before_values)
        incomplete_after = len(successful) - len(after_values)
        if incomplete_before or incomplete_after:
            print(
                f"    incomplete {incomplete_before} -> {incomplete_after} "
                f"(reversed timestamps {before_reversed} -> {after_reversed})"
            )
            insufficient = True
            continue
        if not before_values:
            continue
        p95_label = "p95" if len(before_values) >= FINAL_SAMPLE_SIZE else "p95 (small sample)"
        median_signal = report_stat(
            "median", median(before_values), median(after_values), 5, 2, metric.absolute_only
        )
        tail_signal = report_stat(
            p95_label, p95(before_values), p95(after_values), 15, 5, metric.absolute_only
        )
        if len(before_values) <= 5:
            before_ms = [value / NANOSECONDS_PER_MS for value in sorted(before_values)]
            after_ms = [value / NANOSECONDS_PER_MS for value in sorted(after_values)]
            print(f"    samples (ms) {before_ms} -> {after_ms}")
        if len(before_values) >= minimum:
            regression |= median_signal or tail_signal
    if unobserved:
        print(f"  unobserved: {', '.join(unobserved)}")
    return regression, insufficient


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("baseline", type=Path)
    parser.add_argument("candidate", type=Path)
    parser.add_argument("--min", type=int, default=FINAL_SAMPLE_SIZE, help="minimum paired successes (default: 30)")
    args = parser.parse_args(argv)
    if args.min < 1:
        parser.error("--min must be positive")
    try:
        baseline = read_attempts(args.baseline)
        candidate = read_attempts(args.candidate)
    except (OSError, ValueError) as error:
        print(f"INSUFFICIENT DATA: {error}", file=sys.stderr)
        return 2

    regression = False
    insufficient = not baseline or not candidate
    for key in sorted(baseline.keys() | candidate.keys()):
        print("scenario={} mode={} fixture={}".format(*(json.dumps(value) for value in key)))
        if key not in baseline or key not in candidate:
            missing = "baseline" if key not in baseline else "candidate"
            print(f"  group missing in {missing}")
        group_regression, group_insufficient = compare_group(
            baseline.get(key, {}), candidate.get(key, {}), args.min
        )
        regression |= group_regression
        insufficient |= group_insufficient
    if regression:
        print("DIFFERENCE DETECTED (status, quality, or timing threshold)")
    if insufficient:
        print("INSUFFICIENT DATA (empty, incompatible, incomplete, or undersampled observations)")
        return 2
    if regression:
        return 1
    print("NO DETECTED DIFFERENCE above the configured thresholds for the observed metrics")
    return 0


if __name__ == "__main__":
    sys.exit(main())
