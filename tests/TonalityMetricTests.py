"""Run with python3 tests/TonalityMetricTests.py. No downloads or scores needed."""
import runpy
import unittest
from pathlib import Path

benchmark = runpy.run_path(str(Path(__file__).resolve().parents[1] / "scripts/benchmark-tonality.py"))


class TonalityMetrics(unittest.TestCase):
    def test_relative_and_nested_keys(self):
        code = benchmark["local_code"]
        self.assertEqual(code(0, False, "vi"), 21)
        self.assertEqual(code(9, True, "III"), 0)
        self.assertEqual(code(9, True, "V/III"), 7)
        self.assertEqual(code(9, True, "iv/iv"), 19)
        self.assertEqual(code(2, False, "bvii"), 12)
        self.assertEqual(code(0, False, "#iv"), 18)

    def test_unknowns_and_directions(self):
        events = benchmark["transitions"]([-1, 0, -1, 0, -1, 9, 0])
        self.assertEqual(events, [(6, 0, 9), (7, 9, 0)])
        matches = benchmark["matches"]
        self.assertEqual(matches([(6, 0, 21), (7, 1, 0)], events, 2), 0)
        self.assertEqual(matches([(4, 0, 9)], events, 1), 0)
        self.assertEqual(matches([(4, 0, 9)], events, 2), 1)

    def test_rapid_returns_only_count_once(self):
        paired = benchmark["paired_bars"]
        expected = [(3, 0, 7), (4, 7, 0), (5, 0, 7)]
        self.assertEqual(list(paired([(5, 0, 7), (7, 0, 7)], expected, 2)), [3, 5])
        self.assertEqual(list(paired([(3, 0, 7), (4, 0, 7)], expected[:1], 2)), [3])

    def test_matches_cannot_cross(self):
        transitions = benchmark["transitions"]
        for truth, prediction in [
            ([0, 0, 0, 7, 0], [7, 7, 7, 0, 7]),
            ([0, 0, 0, 0, 7, 0], [0, 7, 7, 0, 0, 7]),
        ]:
            for tolerance in (1, 2):
                pairs = benchmark["ordered_pairs"](transitions(prediction), transitions(truth), tolerance)
                self.assertEqual(len(pairs), 1)

    def test_prefer_count_then_shorter_total_error(self):
        pairs = benchmark["ordered_pairs"]
        expected = [(3, 0, 7), (4, 7, 0), (5, 0, 7)]
        self.assertEqual(pairs([(5, 0, 7)], expected, 2), [(5, 5)])
        self.assertEqual(pairs([(5, 0, 7), (7, 0, 7)], expected, 2), [(5, 3), (7, 5)])
        self.assertEqual(pairs([], expected, 2), [])
        self.assertEqual(pairs(expected, [], 2), [])

    def test_displayed_cues_and_automatic_lessons(self):
        counts = benchmark["display_counts"]
        truth = [0, 0, 7, 7, 7, 0]
        visible = counts({"shown": [[3, 0, 7]], "lesson_home": 0,
                          "lesson_regions": [[1, 4, 0], [3, 6, 7]]}, 0, truth)
        self.assertEqual((visible["shown"], visible["hits"], visible["labels"]), (1, 1, 2))
        self.assertEqual((visible["home"], visible["home_ok"]), (1, 1))
        self.assertEqual((visible["lessons"], visible["lessons_ok"]), (2, 1))
        hidden = counts({"shown": [], "lesson_home": -1, "lesson_regions": []}, 0, truth)
        self.assertEqual((hidden["shown"], hidden["hits"], hidden["labels"]), (0, 0, 2))
        self.assertEqual((hidden["home"], hidden["lessons"]), (0, 0))

    def test_count_every_reference_in_one_bin(self):
        events = benchmark["transitions"]([0] * 4 + [7] * 5 + [0] * 3 + [21] * 2 + [0] * 4)
        self.assertEqual(list(benchmark["lengths"](events, 18)),
                         [(5, "long"), (10, "three"), (13, "short"), (15, "short")])
        self.assertEqual(list(benchmark["lengths"]([], 1)), [])


if __name__ == "__main__":
    unittest.main()
