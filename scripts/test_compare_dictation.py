import contextlib
from copy import deepcopy
import io
import json
from pathlib import Path
import tempfile
import unittest

from scripts import compare_dictation


MS = 1_000_000


def attempt(index=0, latency=100 * MS, **overrides):
    stop = (10 + index) * 10 * MS
    raw = stop + latency
    return {
        "id": f"short-{index}",
        "scenario": "short",
        "mode": "replay",
        "fixture": "synthetic-short",
        "status": "ok",
        "quality": "synthetic-digest",
        "events": {"stopIntent": stop, "rawReady": raw, "formatted": raw + MS},
        **overrides,
    }


class CompareDictationTests(unittest.TestCase):
    def run_comparison(self, baseline, candidate, minimum=1):
        with tempfile.TemporaryDirectory() as directory:
            paths = [Path(directory) / filename for filename in ("before.jsonl", "after.jsonl")]
            for path, rows in zip(paths, (baseline, candidate)):
                path.write_text("".join(json.dumps(row) + "\n" for row in rows), encoding="utf-8")
            output = io.StringIO()
            args = list(map(str, paths))
            if minimum is not None:
                args += ["--min", str(minimum)]
            with contextlib.redirect_stdout(output), contextlib.redirect_stderr(output):
                result = compare_dictation.main(args)
        return result, output.getvalue()

    def test_pairs_by_identity_with_overlapping_attempts_and_shuffled_rows(self):
        baseline = [attempt(), attempt(1, latency=0)]
        result, output = self.run_comparison(baseline, list(reversed(baseline)), minimum=2)
        self.assertEqual(result, 0)
        self.assertIn("paired successes 2", output)
        self.assertIn("samples (ms) [0.0, 100.0] -> [0.0, 100.0]", output)
        self.assertIn("unobserved: firstPCM - startIntent", output)

    def test_same_fixture_with_different_mode_is_incompatible(self):
        result, output = self.run_comparison([attempt()], [attempt(mode="microphone")])
        self.assertEqual(result, 2)
        self.assertIn("group missing in baseline", output)
        self.assertIn("group missing in candidate", output)

    def test_different_repeat_ids_are_incompatible(self):
        result, output = self.run_comparison([attempt()], [attempt(1)])
        self.assertEqual(result, 2)
        self.assertIn("unmatched attempt IDs: baseline 1, candidate 1", output)

    def test_duplicate_attempts_and_invalid_timestamps_are_input_errors(self):
        invalid = attempt()
        invalid["events"]["stopIntent"] = True
        for rows, message in (([attempt(), attempt()], "duplicate"), ([invalid], "integer")):
            with self.subTest(message=message):
                result, output = self.run_comparison(rows, [attempt()])
                self.assertEqual(result, 2)
                self.assertIn(message, output)

    def test_missing_required_markers_are_incomplete(self):
        missing = attempt()
        del missing["events"]["formatted"]
        result, output = self.run_comparison([missing], [missing])
        self.assertEqual(result, 2)
        self.assertIn("formatted - rawReady: valid 0 -> 0", output)

    def test_missing_optional_markers_matter_once_observed(self):
        baseline = [attempt(), attempt(1)]
        candidate = deepcopy(baseline)
        for row in baseline:
            row["events"]["firstEvent"] = row["events"]["formatted"]
        candidate[0]["events"]["firstEvent"] = candidate[0]["events"]["formatted"]
        result, output = self.run_comparison(baseline, candidate, minimum=1)
        self.assertEqual(result, 2)
        self.assertIn("firstEvent - stopIntent: valid 2 -> 1", output)

    def test_optional_stage_detects_a_start_without_an_end(self):
        incomplete = attempt()
        incomplete["events"]["decodeBegin"] = 0
        result, output = self.run_comparison([incomplete], [incomplete])
        self.assertEqual(result, 2)
        self.assertIn("decodeEnd - decodeBegin: valid 0 -> 0", output)

    def test_reversed_timestamps_are_incomplete(self):
        bad = attempt()
        bad["events"]["rawReady"] = 0
        result, output = self.run_comparison([attempt()], [bad])
        self.assertEqual(result, 2)
        self.assertIn("reversed timestamps 0 -> 1", output)

    def test_cancelled_attempts_are_counted_but_excluded_from_timing(self):
        cancelled = attempt(1, status="cancelled", quality="", events={})
        baseline = [attempt(), cancelled]
        result, output = self.run_comparison(baseline, baseline)
        self.assertEqual(result, 0)
        self.assertIn('status "cancelled" 1 -> 1', output)
        self.assertIn("paired successes 1", output)

    def test_new_failure_and_changed_digest_block_a_speedup(self):
        baseline = [attempt(), attempt(1), attempt(2)]
        candidate = [
            attempt(latency=MS),
            attempt(1, status="error", quality="", events={}),
            attempt(2, latency=MS, quality="changed-digest"),
        ]
        result, output = self.run_comparison(baseline, candidate)
        self.assertEqual(result, 1)
        self.assertIn("changed statuses 1, changed quality digests 1", output)
        self.assertNotIn("changed-digest", output)

    def test_quality_must_match_by_pair_even_if_digests_are_redistributed(self):
        baseline = [attempt(), attempt(1, quality="another-digest")]
        candidate = [attempt(quality="another-digest"), attempt(1)]
        result, output = self.run_comparison(baseline, candidate)
        self.assertEqual(result, 1)
        self.assertIn("changed quality digests 2", output)

    def test_quality_change_in_cancelled_attempt_is_reported(self):
        baseline = [attempt(), attempt(1, status="cancelled", quality="", events={})]
        candidate = [attempt(), attempt(1, status="cancelled", quality="unexpected", events={})]
        result, output = self.run_comparison(baseline, candidate)
        self.assertEqual(result, 1)
        self.assertIn("changed statuses 0, changed quality digests 1", output)

    def test_median_and_nearest_rank_p95_are_checked_independently(self):
        baseline = [attempt(index) for index in range(20)]
        forced_tail = [attempt(index, latency=(120 if index >= 18 else 100) * MS) for index in range(20)]
        result, output = self.run_comparison(baseline, forced_tail)
        self.assertEqual(result, 1)
        self.assertIn("median 100.000 -> 100.000 ms", output)
        self.assertIn("p95 (small sample) 100.000 -> 120.000 ms (+20.000 ms, +20.00%) [threshold exceeded]", output)
        forced_median = [attempt(index, latency=103 * MS) for index in range(20)]
        result, output = self.run_comparison(baseline, forced_median)
        self.assertEqual(result, 1)
        self.assertIn("median 100.000 -> 103.000 ms (+3.000 ms, +3.00%) [threshold exceeded]", output)

    def test_small_formatting_stage_uses_absolute_threshold(self):
        baseline = attempt()
        candidate = deepcopy(baseline)
        candidate["events"]["formatted"] += 4 * MS
        result, output = self.run_comparison([baseline], [candidate])
        self.assertEqual(result, 0)
        self.assertIn("median 1.000 -> 5.000 ms (+4.000 ms, +400.00%)", output)

    def test_empty_files_and_error_only_series_are_insufficient(self):
        failed = [attempt(status="empty", quality="", events={})]
        for rows in ([], failed):
            with self.subTest(rows=len(rows)):
                result, output = self.run_comparison(rows, rows)
                self.assertEqual(result, 2)
                self.assertIn("INSUFFICIENT DATA", output)

    def test_default_requires_thirty_paired_successes(self):
        rows = [attempt(index) for index in range(30)]
        self.assertEqual(self.run_comparison(rows[:-1], rows[:-1], minimum=None)[0], 2)
        self.assertEqual(self.run_comparison(rows, rows, minimum=None)[0], 0)


if __name__ == "__main__":
    unittest.main()
