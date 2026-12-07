import unittest

import coverage_summary as summary

LCOV = """SF:lib/a.dart
DA:1,1
LF:4
LH:3
end_of_record
SF:lib/l10n/app_localizations_en.dart
LF:100
LH:0
end_of_record
SF:lib/b.dart
LF:2
LH:1
end_of_record
"""


class CoverageSummaryTests(unittest.TestCase):
    def test_generated_files_are_left_out(self):
        self.assertEqual(
            summary.parse(LCOV), {"lib/a.dart": (4, 3), "lib/b.dart": (2, 1)}
        )

    def test_table_lists_the_least_covered_file_first_and_totals(self):
        lines = summary.table(summary.parse(LCOV)).splitlines()

        self.assertIn("lib/b.dart", lines[2])
        self.assertIn("lib/a.dart", lines[3])
        self.assertIn("4/6", lines[-1])
        self.assertIn("66.7%", lines[-1])

    def test_a_file_without_lines_counts_as_covered(self):
        self.assertEqual(summary.percent(0, 0), 100.0)


if __name__ == "__main__":
    unittest.main()
