import json
import os
import tempfile
import unittest

import collector


class ToEpochTest(unittest.TestCase):
    def test_passthrough_seconds(self):
        self.assertEqual(collector.to_epoch(1795395299), 1795395299.0)

    def test_milliseconds(self):
        self.assertEqual(collector.to_epoch(1795395299000), 1795395299.0)

    def test_iso(self):
        self.assertEqual(collector.to_epoch("2026-11-20T22:59:59+00:00"), 1795215599.0)

    def test_missing(self):
        self.assertIsNone(collector.to_epoch(None))
        self.assertIsNone(collector.to_epoch("not a date"))


class CodexWindowTest(unittest.TestCase):
    def test_known_windows(self):
        self.assertEqual(collector.codex_window(300), "5h")
        self.assertEqual(collector.codex_window(10080), "weekly")
        self.assertEqual(collector.codex_window(44640), "monthly")

    def test_unknown_falls_back(self):
        self.assertEqual(collector.codex_window(None), "weekly")
        self.assertEqual(collector.codex_window("oops"), "weekly")


class CodexLogTest(unittest.TestCase):
    def write(self, lines):
        handle = tempfile.NamedTemporaryFile("w", suffix=".jsonl", delete=False)
        for line in lines:
            handle.write(line + "\n")
        handle.close()
        self.addCleanup(os.unlink, handle.name)
        return handle.name

    def test_last_token_count_wins(self):
        path = self.write(
            [
                json.dumps({"type": "event_msg", "payload": {"type": "token_count", "rate_limits": {"primary": {"used_percent": 1}}}}),
                "not json",
                json.dumps({"type": "event_msg", "payload": {"type": "token_count", "rate_limits": {"primary": {"used_percent": 2}}}}),
            ]
        )
        found = collector.last_codex_rate_limits(path)
        self.assertEqual(found["rate_limits"]["primary"]["used_percent"], 2)

    def test_event_timestamp_is_observation_time(self):
        path = self.write([
            json.dumps({
                "timestamp": "2026-11-16T12:47:50.650Z",
                "type": "event_msg",
                "payload": {"type": "token_count", "rate_limits": {"primary": {"used_percent": 1}}},
            })
        ])
        found = collector.last_codex_rate_limits(path)
        self.assertAlmostEqual(found["observed_at"], 1794833270.65, places=2)

    def test_no_rate_limits(self):
        path = self.write([json.dumps({"type": "event_msg", "payload": {"type": "token_count"}})])
        self.assertIsNone(collector.last_codex_rate_limits(path))

    def test_tail_read_keeps_latest_lines(self):
        path = self.write([json.dumps({"i": i}) for i in range(50)])
        lines = collector.read_tail_lines(path, max_lines=5)
        self.assertEqual([json.loads(line)["i"] for line in lines], [45, 46, 47, 48, 49])

    def test_tail_read_keeps_a_complete_first_line(self):
        body = "".join(f"line{i}aaaa\n" for i in range(10))  # 10 bytes per line
        with tempfile.NamedTemporaryFile("w", suffix=".log", delete=False) as handle:
            handle.write(body)
        self.addCleanup(os.unlink, handle.name)
        self.assertEqual(collector.read_tail_lines(handle.name, max_lines=10, max_bytes=20)[0], "line8aaaa")
        self.assertEqual(len(collector.read_tail_lines(handle.name, max_lines=10, max_bytes=20)), 2)

    def test_sessions_are_newest_first(self):
        with tempfile.TemporaryDirectory() as root:
            for index in range(3):
                path = os.path.join(root, f"{index}.jsonl")
                with open(path, "w") as handle:
                    handle.write("{}\n")
                os.utime(path, (1000 + index, 1000 + index))
            self.assertEqual(
                [os.path.basename(path) for path, _ in collector.codex_sessions(2, root)],
                ["2.jsonl", "1.jsonl"],
            )


class ClaudeIntervalTest(unittest.TestCase):
    def test_skips_until_the_next_window(self):
        instance = collector.Collector("remilis")
        instance.now = 1000.0
        self.assertTrue(instance.claude_due())
        instance.claude_next_at = 1000.0 + collector.CLAUDE_MIN_INTERVAL
        self.assertFalse(instance.claude_due())
        instance.now = instance.claude_next_at
        self.assertTrue(instance.claude_due())


class PiAuthTest(unittest.TestCase):
    def test_provider_key_is_read_from_the_pi_auth_file(self):
        handle = tempfile.NamedTemporaryFile("w", suffix=".json", delete=False)
        json.dump({"fireworks": {"key": "fw_test"}}, handle)
        handle.close()
        self.addCleanup(os.unlink, handle.name)
        self.assertEqual(collector.pi_provider_key("fireworks", handle.name), "fw_test")


class FireworksMoneyTest(unittest.TestCase):
    def test_units_and_nanos_are_one_amount(self):
        self.assertAlmostEqual(collector.money_amount({"units": "12", "nanos": 500000000}), 12.5)

    def test_malformed_amount_is_missing(self):
        self.assertIsNone(collector.money_amount(None))
        self.assertIsNone(collector.money_amount({"units": "oops"}))


def metrics_of(instance):
    return {m["name"]: m for m in instance.otlp_body()["resourceMetrics"][0]["scopeMetrics"][0]["metrics"]}


def attrs_of(metric, index=0):
    return {a["key"]: a["value"]["stringValue"] for a in metric["gauge"]["dataPoints"][index]["attributes"]}


class FireworksSpendTest(unittest.TestCase):
    def test_summary_sums_its_line_items(self):
        summary = {
            "lineItems": [
                {"totalCost": {"units": "2", "nanos": 0}},
                {"totalCost": {"units": "0", "nanos": 250000000}},
                {"totalCost": None},
            ]
        }
        self.assertAlmostEqual(collector.fireworks_spend(summary), 2.25)

    def test_empty_ledger_is_zero(self):
        self.assertEqual(collector.fireworks_spend({"lineItems": []}), 0.0)

    def test_no_spend_cap_is_reported(self):
        quotas = {"quotas": [{"name": "accounts/x/quotas/monthly-spend-usd", "value": "9999999"}]}
        self.assertIsNone(collector.fireworks_spend_cap(quotas))

    def test_configured_cap_is_reported(self):
        quotas = {"quotas": [{"name": "accounts/x/quotas/monthly-spend-usd", "value": "40"}]}
        self.assertEqual(collector.fireworks_spend_cap(quotas), 40.0)


class FireworksCollectTest(unittest.TestCase):
    def install(self, instance, responses):
        original_http = collector.http_json
        original_key = collector.pi_provider_key
        collector.http_json = lambda url, headers=None, timeout=10: responses(url)
        collector.pi_provider_key = lambda provider: "fw_test"
        self.addCleanup(setattr, collector, "http_json", original_http)
        self.addCleanup(setattr, collector, "pi_provider_key", original_key)
        instance.fireworks_account_id = "toqoz"

    def test_monthly_spend_limit_and_balance(self):
        instance = collector.Collector("remilis")
        instance.now = 1795390000.0

        def responses(url):
            if url.endswith("/balance"):
                return {"money": {"currencyCode": "USD", "units": "3", "nanos": 0}}
            if url.endswith("/quotas"):
                return {"quotas": [{"name": "accounts/toqoz/quotas/monthly-spend-usd", "value": "40"}]}
            if "/billing/summary" in url:
                return {"lineItems": [{"totalCost": {"units": "10", "nanos": 0}}]}
            raise AssertionError(url)

        self.install(instance, responses)
        instance.collect_fireworks()
        metrics = metrics_of(instance)
        self.assertEqual(metrics["quota_used_usd"]["gauge"]["dataPoints"][0]["asDouble"], 10.0)
        self.assertEqual(metrics["quota_limit_usd"]["gauge"]["dataPoints"][0]["asDouble"], 40.0)
        self.assertEqual(metrics["quota_used_percent"]["gauge"]["dataPoints"][0]["asDouble"], 25.0)
        self.assertEqual(metrics["credit_balance_usd"]["gauge"]["dataPoints"][0]["asDouble"], 3.0)
        self.assertEqual(attrs_of(metrics["quota_used_usd"]), {"service": "fireworks", "window": "monthly"})
        self.assertEqual(attrs_of(metrics["credit_balance_usd"]), {"service": "fireworks"})

    def test_uncapped_account_reports_no_percentage(self):
        instance = collector.Collector("remilis")
        instance.now = 1795390000.0

        def responses(url):
            if url.endswith("/balance"):
                return {"money": {"currencyCode": "USD", "units": "0", "nanos": 0}}
            if url.endswith("/quotas"):
                return {"quotas": [{"name": "accounts/toqoz/quotas/monthly-spend-usd", "value": "9999999"}]}
            if "/billing/summary" in url:
                return {"lineItems": []}
            raise AssertionError(url)

        self.install(instance, responses)
        instance.collect_fireworks()
        names = set(metrics_of(instance))
        self.assertIn("quota_used_usd", names)
        self.assertNotIn("quota_limit_usd", names)
        self.assertNotIn("quota_used_percent", names)

    def test_month_window_brackets_the_current_month(self):
        instance = collector.Collector("remilis")
        instance.now = 1795390000.0

        def responses(url):
            if "/billing/summary" in url:
                return {"lineItems": []}
            return {"money": {"currencyCode": "USD", "units": "0"}, "quotas": []}

        self.install(instance, responses)
        instance.collect_fireworks()
        metrics = metrics_of(instance)
        start, _ = collector.month_bounds(instance.now)
        resets = int(metrics["quota_resets_at_seconds"]["gauge"]["dataPoints"][0]["asInt"])
        self.assertGreater(resets, instance.now)
        self.assertGreater(resets, start)
        self.assertEqual(
            metrics["quota_window_seconds"]["gauge"]["dataPoints"][0]["asDouble"],
            float(resets - start),
        )

    def test_a_second_pass_inside_the_interval_is_skipped(self):
        instance = collector.Collector("remilis")
        instance.now = 1795390000.0
        calls = []

        def responses(url):
            calls.append(url)
            if "/billing/summary" in url:
                return {"lineItems": []}
            return {"money": {"currencyCode": "USD", "units": "0"}, "quotas": []}

        self.install(instance, responses)
        instance.collect_fireworks()
        seen = len(calls)
        self.assertGreater(seen, 0)
        instance.now += collector.FIREWORKS_MIN_INTERVAL - 1
        instance.collect_fireworks()
        self.assertEqual(len(calls), seen)


class TokenParsingTest(unittest.TestCase):
    def test_claude_usage_is_split_into_kinds(self):
        record = {"message": {"usage": {
            "input_tokens": 2, "output_tokens": 227,
            "cache_read_input_tokens": 13765, "cache_creation_input_tokens": 17263}}}
        self.assertEqual(collector.claude_token_deltas(record),
                         {"input": 2, "output": 227, "cache_read": 13765, "cache_write": 17263})

    def test_codex_last_usage_excludes_cached_from_input(self):
        record = {"payload": {"type": "token_count", "info": {"last_token_usage": {
            "input_tokens": 240554, "cached_input_tokens": 239616, "output_tokens": 205}}}}
        self.assertEqual(collector.codex_token_deltas(record),
                         {"input": 938, "output": 205, "cache_read": 239616})

    def test_pi_usage_is_keyed_by_kind(self):
        record = {"type": "message", "message": {"role": "assistant", "usage": {
            "input": 25386, "output": 139, "cacheRead": 7, "cacheWrite": 0}}}
        self.assertEqual(collector.pi_token_deltas(record),
                         {"input": 25386, "output": 139, "cache_read": 7, "cache_write": 0})

    def test_unrelated_records_are_ignored(self):
        self.assertIsNone(collector.claude_token_deltas({"type": "user"}))
        self.assertIsNone(collector.codex_token_deltas({"payload": {"type": "turn"}}))
        self.assertIsNone(collector.pi_token_deltas({"type": "message", "message": {"role": "user"}}))

    def test_duplicate_claude_messages_count_once(self):
        with tempfile.TemporaryDirectory() as directory:
            path = os.path.join(directory, "session.jsonl")
            line = json.dumps({"timestamp": "2026-11-19T00:00:00Z", "message": {
                "id": "msg_1", "model": "claude-x",
                "usage": {"input_tokens": 10, "output_tokens": 1}}})
            with open(path, "w") as handle:
                handle.write(line + "\n" + line + "\n")
            instance = collector.Collector("remilis")
            instance.now = collector.to_epoch("2026-11-19T01:00:00Z")
            instance._scan_first_time("claude_code", path, collector.claude_token_deltas, instance.now - 3600)
            self.assertEqual(instance.tokens["claude_code"]["anthropic"]["claude-x"]["input"], 10)

    def test_tail_read_starts_after_the_previous_offset(self):
        with tempfile.TemporaryDirectory() as directory:
            path = os.path.join(directory, "session.jsonl")
            first = json.dumps({"timestamp": "2026-11-19T00:00:00Z", "message": {"id": "a", "model": "claude-x", "usage": {"input_tokens": 5}}})
            second = json.dumps({"timestamp": "2026-11-19T00:01:00Z", "message": {"id": "b", "model": "claude-x", "usage": {"input_tokens": 7}}})
            with open(path, "w") as handle:
                handle.write(first + "\n")
            instance = collector.Collector("remilis")
            instance.now = collector.to_epoch("2026-11-19T01:00:00Z")
            instance._scan_first_time("claude_code", path, collector.claude_token_deltas, instance.now - 7200)
            with open(path, "a") as handle:
                handle.write(second + "\n")
            instance._scan_tail("claude_code", path, collector.claude_token_deltas, instance.offsets[path])
            self.assertEqual(instance.tokens["claude_code"]["anthropic"]["claude-x"]["input"], 12)


NOW = collector.to_epoch("2026-12-01T12:00:00Z")
NOW_MS = int(NOW * 1000)


def dsh_header(seeded=False):
    return {"type": "session", "version": 4, "id": "s", "createdAt": NOW_MS, "isSeeded": seeded}


def dsh_event(seq, kind, data, minutes_ago=10):
    return {"type": kind, "seq": seq, "time": NOW_MS - minutes_ago * 60_000, "data": data}


def dsh_message(seq, usage, minutes_ago=10):
    return dsh_event(seq, "assistant/message", {"turn": 1, "step": 1, "usage": usage}, minutes_ago)


ROUTE = {"provider": "ollama-cloud", "model": "deepseek-v4.1-flash", "contextWindow": 1048576}


class DeepSeekHarnessTokenTest(unittest.TestCase):
    def setUp(self):
        self.root = tempfile.mkdtemp()
        self.addCleanup(lambda: __import__("shutil").rmtree(self.root))
        self.session = os.path.join(self.root, "--project--", "session-1")
        os.makedirs(self.session)
        self.path = os.path.join(self.session, "session.v4.jsonl.zstd")

    def append(self, rows, path=None):
        """Append one durable batch: a single Zstandard frame, as the harness does."""
        text = "".join(json.dumps(row) + "\n" for row in rows).encode()
        with open(path or self.path, "ab") as handle:
            handle.write(collector.zstd.compress(text))

    def scan(self, instance=None):
        instance = instance or collector.Collector("forge01")
        instance.now = NOW
        instance._collect_dsh_tokens(self.root, NOW - collector.TOKEN_HISTORY_SECONDS)
        return instance

    def totals(self, instance, store="tokens"):
        return getattr(instance, store).get("deepseek_harness", {})

    def test_usage_is_split_into_disjoint_kinds(self):
        self.assertEqual(
            collector.dsh_token_deltas({"inputTokens": 790, "outputTokens": 2442,
                                        "totalTokens": 387360, "cacheReadTokens": 384128}),
            {"input": 790, "output": 2442, "cache_read": 384128, "cache_write": 0},
        )

    def test_fork_copied_usage_is_not_counted(self):
        self.append([
            dsh_header(seeded=True),
            dsh_event(0, "request/context", ROUTE),
            dsh_message(1, {"inputTokens": 1000, "outputTokens": 10}),
            dsh_event(2, "session/end-seed", {}),
            dsh_message(3, {"inputTokens": 2000, "outputTokens": 20}),
            dsh_event(4, "session/end-seed", {"inherited": True}),
            dsh_message(5, {"inputTokens": 7, "outputTokens": 3, "cacheReadTokens": 90}),
        ])
        kinds = self.totals(self.scan())["ollama-cloud"]["deepseek-v4.1-flash"]
        self.assertEqual((kinds["input"], kinds["output"], kinds["cache_read"]), (7, 3, 90))

    def test_compaction_and_failed_attempts_are_counted(self):
        self.append([
            dsh_header(),
            dsh_event(0, "request/context", ROUTE),
            dsh_event(1, "compaction/summary", {
                "provider": "opencode-go", "model": "glm-5.3",
                "usage": {"inputTokens": 5, "outputTokens": 6, "cacheReadTokens": 7}}),
            dsh_event(2, "assistant/attempt", {"turn": 1, "step": 1, "stream": [
                {"type": "chunk", "chunk": {"type": "usage", "usage": {"inputTokens": 1}}},
                {"type": "chunk", "chunk": {"type": "usage", "usage": {"inputTokens": 4, "outputTokens": 2}}},
                {"type": "chunk", "chunk": {"type": "finish"}},
            ]}),
            dsh_event(3, "assistant/attempt", {"turn": 1, "step": 2, "stream": [
                {"type": "chunk", "chunk": {"type": "usage", "usage": {"inputTokens": 0, "outputTokens": 0}}},
            ]}),
        ])
        totals = self.totals(self.scan())
        self.assertEqual(totals["opencode-go"]["glm-5.3"]["cache_read"], 7)
        self.assertEqual(totals["ollama-cloud"]["deepseek-v4.1-flash"]["input"], 4)
        self.assertEqual(totals["ollama-cloud"]["deepseek-v4.1-flash"]["output"], 2)

    def test_first_sight_counts_only_the_token_window(self):
        self.append([
            dsh_header(),
            dsh_event(0, "request/context", ROUTE),
            dsh_message(1, {"inputTokens": 100}, minutes_ago=8 * 24 * 60),
            dsh_message(2, {"inputTokens": 5}),
        ])
        instance = self.scan()
        self.assertEqual(self.totals(instance)["ollama-cloud"]["deepseek-v4.1-flash"]["input"], 5)
        self.assertEqual(self.totals(instance, "live"), {})

    def test_appended_frames_are_counted_once_as_live(self):
        self.append([dsh_header(), dsh_event(0, "request/context", ROUTE), dsh_message(1, {"inputTokens": 5})])
        instance = self.scan()
        self.append([dsh_message(2, {"inputTokens": 7}, minutes_ago=1)])
        self.scan(instance)
        self.scan(instance)
        self.assertEqual(self.totals(instance)["ollama-cloud"]["deepseek-v4.1-flash"]["input"], 12)
        self.assertEqual(self.totals(instance, "live")["ollama-cloud"]["deepseek-v4.1-flash"]["input"], 7)

    def test_a_torn_final_frame_waits_for_the_writer(self):
        self.append([dsh_header(), dsh_event(0, "request/context", ROUTE), dsh_message(1, {"inputTokens": 5})])
        instance = self.scan()
        frame = collector.zstd.compress((json.dumps(dsh_message(2, {"inputTokens": 7}, minutes_ago=1)) + "\n").encode())
        with open(self.path, "ab") as handle:
            handle.write(frame[:-3])
        self.scan(instance)
        self.assertEqual(self.totals(instance)["ollama-cloud"]["deepseek-v4.1-flash"]["input"], 5)
        with open(self.path, "ab") as handle:
            handle.write(frame[-3:])
        self.scan(instance)
        self.assertEqual(self.totals(instance)["ollama-cloud"]["deepseek-v4.1-flash"]["input"], 12)
        self.assertEqual(instance.errors, {})

    def test_a_rewritten_log_is_filtered_by_seq(self):
        rows = [dsh_header(), dsh_event(0, "request/context", ROUTE), dsh_message(1, {"inputTokens": 5})]
        self.append(rows)
        instance = self.scan()
        # Torn-tail recovery rewrites the file, so the stored offset no longer
        # lands on a frame boundary.
        os.unlink(self.path)
        self.append(rows[:1])
        self.append(rows[1:] + [dsh_message(2, {"inputTokens": 7}, minutes_ago=1)])
        self.scan(instance)
        self.assertEqual(self.totals(instance)["ollama-cloud"]["deepseek-v4.1-flash"]["input"], 12)

    def test_a_new_generation_is_filtered_by_time(self):
        self.append([dsh_header(), dsh_event(0, "request/context", ROUTE), dsh_message(1, {"inputTokens": 5})])
        instance = self.scan()
        # A format migration copies the history into the next generation and
        # may renumber it; only events after the last one seen are new.
        successor = os.path.join(self.session, "session.v5.jsonl.zstd")
        self.append([
            dsh_header(),
            dsh_event(10, "request/context", ROUTE),
            dsh_message(11, {"inputTokens": 5}),
            dsh_message(12, {"inputTokens": 7}, minutes_ago=1),
        ], successor)
        self.scan(instance)
        self.assertEqual(self.totals(instance)["ollama-cloud"]["deepseek-v4.1-flash"]["input"], 12)

    def test_progress_survives_a_restart(self):
        state = os.path.join(self.root, "state.json")
        self.append([dsh_header(), dsh_event(0, "request/context", ROUTE), dsh_message(1, {"inputTokens": 5})])
        first = self.scan(collector.Collector("forge01", state))
        first._save_state()
        self.append([dsh_message(2, {"inputTokens": 7}, minutes_ago=1)])
        second = self.scan(collector.Collector("forge01", state))
        self.assertEqual(self.totals(second)["ollama-cloud"]["deepseek-v4.1-flash"]["input"], 12)
        self.assertEqual(self.totals(second, "live")["ollama-cloud"]["deepseek-v4.1-flash"]["input"], 7)

    def test_plain_logs_are_read_up_to_the_last_complete_line(self):
        path = os.path.join(self.session, "session.v4.jsonl")
        with open(path, "w") as handle:
            handle.write(json.dumps(dsh_header()) + "\n")
            handle.write(json.dumps(dsh_event(0, "request/context", ROUTE)) + "\n")
            handle.write(json.dumps(dsh_message(1, {"inputTokens": 5})) + "\n")
            handle.write(json.dumps(dsh_message(2, {"inputTokens": 7}))[:20])
        instance = self.scan()
        self.assertEqual(self.totals(instance)["ollama-cloud"]["deepseek-v4.1-flash"]["input"], 5)


class WindowSecondsTest(unittest.TestCase):
    def test_nominal_lengths_follow_the_window(self):
        instance = collector.Collector("remilis")
        instance.quota("claude_code", "5h", used_percent=10)
        instance.quota("claude_code", "weekly", used_percent=20)
        metrics = {m["name"]: m for m in instance.otlp_body()["resourceMetrics"][0]["scopeMetrics"][0]["metrics"]}
        values = [p["asDouble"] for p in metrics["quota_window_seconds"]["gauge"]["dataPoints"]]
        self.assertEqual(values, [18000.0, 604800.0])

    def test_explicit_length_wins(self):
        instance = collector.Collector("remilis")
        instance.quota("codex", "weekly", used_percent=20, window_seconds=3600)
        metrics = {m["name"]: m for m in instance.otlp_body()["resourceMetrics"][0]["scopeMetrics"][0]["metrics"]}
        self.assertEqual(metrics["quota_window_seconds"]["gauge"]["dataPoints"][0]["asDouble"], 3600.0)


class ErrorStateTest(unittest.TestCase):
    def test_counters_survive_a_restart(self):
        with tempfile.TemporaryDirectory() as directory:
            state = os.path.join(directory, "state.json")
            first = collector.Collector("remilis", state)
            first.fail("codex", RuntimeError("boom"))
            first._save_state()
            second = collector.Collector("remilis", state)
            second.fail("codex", RuntimeError("boom"))
            body = second.otlp_body()
            metrics = {m["name"]: m for m in body["resourceMetrics"][0]["scopeMetrics"][0]["metrics"]}
            counts = {
                p["attributes"][0]["value"]["stringValue"]: p["asInt"]
                for p in metrics["collector_errors_total"]["sum"]["dataPoints"]
            }
            self.assertEqual(counts["codex"], "2")

    def test_broken_state_is_ignored(self):
        with tempfile.TemporaryDirectory() as directory:
            state = os.path.join(directory, "state.json")
            with open(state, "w") as handle:
                handle.write("{not json")
            instance = collector.Collector("remilis", state)
            self.assertEqual(instance.errors, {})


class OtlpBodyTest(unittest.TestCase):
    def test_gauge_datapoints_and_host(self):
        instance = collector.Collector("remilis")
        instance.quota("claude_code", "weekly", used_percent=58, resets_at=1795397999, observed_at=1795390000)
        body = instance.otlp_body()
        resource = body["resourceMetrics"][0]["resource"]["attributes"]
        self.assertEqual(
            resource,
            [
                {"key": "host.name", "value": {"stringValue": "remilis"}},
                {"key": "service.name", "value": {"stringValue": "quota-collector"}},
            ],
        )
        metrics = {m["name"]: m for m in body["resourceMetrics"][0]["scopeMetrics"][0]["metrics"]}
        self.assertEqual(
            set(metrics),
            {"quota_used_percent", "quota_resets_at_seconds", "quota_observed_at_seconds",
             "quota_window_seconds", "collector_errors_total"},
        )
        point = metrics["quota_used_percent"]["gauge"]["dataPoints"][0]
        self.assertEqual(point["asDouble"], 58.0)
        self.assertEqual(
            point["attributes"],
            [
                {"key": "service", "value": {"stringValue": "claude_code"}},
                {"key": "window", "value": {"stringValue": "weekly"}},
            ],
        )
        self.assertEqual(metrics["quota_resets_at_seconds"]["gauge"]["dataPoints"][0]["asInt"], "1795397999")

    def test_errors_become_monotonic_sum(self):
        instance = collector.Collector("forge01")
        instance.fail("codex", RuntimeError("boom"))
        instance.fail("codex", RuntimeError("boom"))
        instance.fail("ollama_cloud", RuntimeError("down"))
        body = instance.otlp_body()
        metrics = {m["name"]: m for m in body["resourceMetrics"][0]["scopeMetrics"][0]["metrics"]}
        errors = metrics["collector_errors_total"]["sum"]
        self.assertTrue(errors["isMonotonic"])
        self.assertEqual(errors["aggregationTemporality"], 2)
        counts = {p["attributes"][0]["value"]["stringValue"]: p["asInt"] for p in errors["dataPoints"]}
        self.assertEqual(counts, {"codex": "2", "ollama_cloud": "1", "claude_code": "0", "opencode_go": "0", "fireworks": "0"})

    def test_scope_attribute_is_optional(self):
        instance = collector.Collector("remilis")
        instance.quota("claude_code", "weekly", used_percent=0, scope="Fable")
        instance.quota("claude_code", "5h", used_percent=1)
        metrics = {m["name"]: m for m in instance.otlp_body()["resourceMetrics"][0]["scopeMetrics"][0]["metrics"]}
        points = metrics["quota_used_percent"]["gauge"]["dataPoints"]
        keys = [tuple(attr["key"] for attr in point["attributes"]) for point in points]
        self.assertIn(("scope", "service", "window"), keys)
        self.assertIn(("service", "window"), keys)


if __name__ == "__main__":
    unittest.main()
