"""Summarise successful synthetic replays separately from failed attempts."""
import collections
import json
import math
import statistics
import sys

for path in sys.argv[1:]:
    groups = collections.defaultdict(list)
    with open(path) as source:
        for line in source:
            row = json.loads(line)
            groups[row["scenario"]].append(row)
    for scenario, rows in groups.items():
        valid = [row for row in rows if row["status"] == "ok"]
        times = sorted((row["events"]["rawReady"] - row["events"]["stopIntent"]) / 1e6 for row in valid)
        print(path, scenario, f"{len(times)}/{len(rows)}", "chunks", sorted(set(r["chunks"] for r in rows)),
              "digests", len(set(r["quality"] for r in valid)),
              f"median {statistics.median(times):.2f} ms" if times else "missing",
              f"p95 {times[math.ceil(.95*len(times))-1]:.2f}" if len(times) >= 30 else [round(t, 2) for t in times])
