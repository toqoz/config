import json
import pathlib
import shutil
import subprocess
import tempfile
import unittest

import api

HOUR = 60  # samples; the test series have one per minute
RESET = 72 * 3600


class DashboardTest(unittest.TestCase):
    def test_usage_table_follows_the_same_rule(self):
        path = pathlib.Path(__file__).parent / "dashboards" / "dashboard.json"
        panels = json.loads(path.read_text(encoding="utf-8"))["panels"]
        table = next(panel for panel in panels if panel["title"] == "使用率とリセット")
        for target in table["targets"]:
            if target["legendFormat"] != "age":
                self.assertIn(api.CURRENT, target["expr"], target["legendFormat"])


@unittest.skipUnless(shutil.which("promtool"), "promtool is not installed")
class CurrentObservationTest(unittest.TestCase):
    """Evaluate the PromQL against samples from hosts that stop reporting."""

    @staticmethod
    def host(name: str, used: int, samples: int, resets_at: int = RESET) -> list[dict]:
        labels = f'{{host_name="{name}", service="claude_code", window="weekly"}}'
        return [
            {"series": f"quota_used_percent{labels}", "values": f"{used}x{samples}"},
            {"series": f"quota_resets_at_seconds{labels}", "values": f"{resets_at}x{samples}"},
            {"series": f"quota_observed_at_seconds{labels}", "values": f"0+60x{samples}"},
        ]

    def assert_used(self, series: list[dict], at: str, expected: int | None) -> None:
        samples = []
        if expected is not None:
            samples = [{"labels": '{service="claude_code", window="weekly"}', "value": expected}]
        case = {
            "interval": "1m",
            "input_series": series,
            "promql_expr_test": [
                {"expr": api.current("quota_used_percent"), "eval_time": at, "exp_samples": samples}
            ],
        }
        with tempfile.TemporaryDirectory() as directory:
            path = pathlib.Path(directory) / "test.json"
            path.write_text(json.dumps({"tests": [case]}), encoding="utf-8")
            result = subprocess.run(
                ["promtool", "test", "rules", str(path)], capture_output=True, text=True
            )
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)

    def test_exhausted_quota_stays_until_the_reset(self):
        series = self.host("remilis", 100, 1 * HOUR)
        self.assert_used(series, "71h59m", 100)
        self.assert_used(series, "72h1m", None)

    def test_value_past_its_reset_stays_for_six_hours(self):
        series = self.host("remilis", 40, 1 * HOUR, resets_at=3600)
        self.assert_used(series, "6h59m", 40)
        self.assert_used(series, "7h1m", None)

    def test_newer_host_wins_over_a_stale_maximum(self):
        series = self.host("forge01", 100, 1 * HOUR) + self.host("remilis", 5, 2 * HOUR)
        self.assert_used(series, "2h", 5)
        self.assert_used(series, "48h", 5)


class VectorTest(unittest.TestCase):
    def test_series_key_defaults(self):
        self.assertEqual(api.series_key({"service": "codex"}), ("codex", "", ""))

    def test_as_vectors_skips_broken_entries(self):
        result = [
            {"metric": {"service": "pi", "window": "5h"}, "value": [1, "42"]},
            {"metric": {"service": "pi"}, "value": []},
            {"metric": {}, "value": [1, "not a number"]},
        ]
        self.assertEqual(api.as_vectors(result), {("pi", "5h", ""): 42.0})


class QuotaTest(unittest.TestCase):
    def test_elapsed_and_overage(self):
        key = ("claude_code", "5h", "")
        now = 1_000_000
        quotas = api.build_quotas(
            used={key: 90.0},
            resets={key: now + 3600},
            observed={key: 30.0},
            windows={key: 18000},
            now=now,
        )
        self.assertEqual(
            quotas,
            [
                {
                    "service": "claude_code",
                    "window": "5h",
                    "scope": None,
                    "used_percent": 90.0,
                    "resets_at": now + 3600,
                    "elapsed_percent": 80.0,
                    "overage_points": 10.0,
                    "age_seconds": 30,
                }
            ],
        )

    def test_reset_in_the_past_counts_as_fully_elapsed(self):
        key = ("codex", "weekly", "")
        quotas = api.build_quotas({key: 10.0}, {key: 0}, {key: 5.0}, {key: 604800}, 1_000_000)
        self.assertEqual(quotas[0]["elapsed_percent"], 100.0)
        self.assertEqual(quotas[0]["overage_points"], -90.0)

    def test_missing_window_leaves_pace_empty(self):
        key = ("pi", "weekly", "")
        quotas = api.build_quotas({key: 10.0}, {key: 1_000_500}, {}, {}, 1_000_000)
        self.assertIsNone(quotas[0]["elapsed_percent"])
        self.assertIsNone(quotas[0]["overage_points"])

    def test_scope_is_preserved_and_rows_are_sorted(self):
        quotas = api.build_quotas(
            used={("claude_code", "weekly", "Fable"): 1.0, ("claude_code", "weekly", ""): 2.0},
            resets={},
            observed={},
            windows={},
            now=1_000_000,
        )
        self.assertEqual([row["scope"] for row in quotas], [None, "Fable"])


class TokenTest(unittest.TestCase):
    def test_rows_join_windows_and_sort_by_week(self):
        day = [
            {"metric": {"service": "pi", "provider": "ollama", "model": "a"}, "value": [1, "10"]},
            {"metric": {"service": "codex", "provider": "openai", "model": "b"}, "value": [1, "5"]},
        ]
        week = [
            {"metric": {"service": "pi", "provider": "ollama", "model": "a"}, "value": [1, "100"]},
            {"metric": {"service": "codex", "provider": "openai", "model": "b"}, "value": [1, "200"]},
        ]
        cached = [{"metric": {"service": "codex", "provider": "openai", "model": "b"}, "value": [1, "180"]}]
        rows = api.build_tokens(day, week, cached)
        self.assertEqual([row["model"] for row in rows], ["b", "a"])
        self.assertEqual(rows[0]["tokens_1d"], 5)
        self.assertEqual(rows[0]["tokens_7d"], 200)
        self.assertEqual(rows[0]["cached_7d"], 180)
        self.assertEqual(rows[1]["cached_7d"], 0)


if __name__ == "__main__":
    unittest.main()
