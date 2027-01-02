# quota-dashboard

One Grafana screen for the usage limits of the AI coding subscriptions this
machine can see, plus a single OTel stack (`grafana/otel-lgtm`) on harbor01 that
also receives Claude Code and Codex telemetry.

| Host | Collects | Runs |
| --- | --- | --- |
| forge01 | yes (posts to `harbor01:43180`) | collector |
| remilis | yes (posts to `harbor01:43180`) | collector |
| harbor01 | no | otel-lgtm stack and quota API |

Grafana: `https://grafana.<tailnet>.ts.net/` from the tailnet, or
`http://localhost:3370` on harbor01 itself. Grafana binds loopback only and
harbor01 publishes it through the Tailscale Service `svc:grafana` on TCP 443
with `tls-terminated-tcp://127.0.0.1:3370`; tailscaled terminates TLS with the
tailnet certificate (the tailnet must define `svc:grafana` and allow harbor01
to serve it, in the tailnet policy repository). `services.otelLgtm.rootUrl` is
set to the same URL so Grafana-generated links stay on HTTPS.
OTLP is on harbor01 at 43180 (HTTP) and 43170 (gRPC); the non-standard host
ports keep the stack clear of other local OTel collectors. Dashboard login is disabled on purpose: the image default
is `admin`/`admin`, which would allow dashboard edits from the local network.
Anonymous access is Viewer only, and dashboards come from this repository via
provisioning. Grafana and Prometheus are loopback only, so the HTTPS endpoints
are the only way in from another host. Anonymous Viewer is bigger than it
sounds: it can run arbitrary read queries against every datasource behind
Grafana (Prometheus, Loki, Tempo, Pyroscope), and the OTLP ports 43170/43180
accept writes from the local network. Treat harbor01 as tailnet-only.

## Data sources

All sources are read-only. Nothing refreshes a token.

| Metric source | Where the data comes from | Notes |
| --- | --- | --- |
| `claude_code` | `GET https://api.anthropic.com/api/oauth/usage` with the OAuth token in the login Keychain (`Claude Code-credentials`) | Account level, includes five-hour, weekly, model-scoped weekly, and spend. Polled every 5 minutes because the endpoint rate-limits tighter loops. An expired token is skipped; Claude Code refreshes it on its next run. |
| `codex` | Newest `~/.codex/sessions/**/*.jsonl`, last `token_count` event's `rate_limits` | Scans sessions newest-first until one has `rate_limits`. Observation time is the event's own `timestamp` (file mtime as fallback). |
| `ollama_cloud` | Local Ollama server: `/api/balance` | The server holds the cloud login, so no API key is needed. |
| `opencode_go` | `GET https://opencode.ai/inference/go/v1/usage` with the `opencode-go` key from `~/.pi/agent/auth.json` | `rolling` / `weekly` / `monthly` percentages and reset times. |
| `fireworks` | Fireworks API with the `fireworks` key from `~/.pi/agent/auth.json`: `accounts` and `users` resolve the account and user, `nexusPlans` picks the plan in force, and `users/{user}/nexusPlanUsage` gives the Nexus monthly plan allowance percentage | Account level, read every 5 minutes. The Nexus monthly plan is the quota meter; a rolling five-hour window is reported when the API returns one. The prepaid credit wallet is not collected: Fireworks usage is the plan percentage plus the token logs. The account is the one the key can see; a multi-account key is an error rather than a guess. |
| `tokens` | Claude Code `~/.claude/projects/**/*.jsonl`, Codex `~/.codex/sessions/**/*.jsonl`, Pi `~/.pi/agent/sessions/**/*.jsonl`, DeepSeek harness `~/.local/share/deepseek-harness/state/sessions/*/*/session.v*.jsonl.zstd` | Tokens are counted from each log once, tracked by byte offset. Claude repeats every assistant message twice; the duplicate id is skipped. Pi is counted under `service="pi"` and the DeepSeek harness under `service="deepseek_harness"`, whatever provider they called. See [DeepSeek harness](#deepseek-harness) for its fork handling. |

Grok Build is intentionally not collected yet.

## Metrics

Gauges, all carrying `host_name` (OTel resource `host.name`) and
`service_name = quota-collector`:

| Metric | Labels | Meaning |
| --- | --- | --- |
| `quota_used_percent` | `service`, `window`, optional `scope` | Used percentage (0–100) |
| `quota_resets_at_seconds` | `service`, `window`, optional `scope` | Reset time (Unix seconds) |
| `quota_observed_at_seconds` | `service`, `window`, optional `scope` | When the source was last read |
| `quota_window_seconds` | `service`, `window`, optional `scope` | Nominal length of the window, so usage can be compared with elapsed time |
| `quota_used_usd`, `quota_limit_usd` | `service`, `window` | Money-based windows |
| `credit_balance_usd` | `service` | Purchased credit balance |
| `tokens_window_total` | `service`, `provider`, `model`, `kind`, `window` | Tokens in the last 24h (`1d`) or 7d (`7d`) per kind, computed from hourly buckets |
| `tokens_total` | `service`, `provider`, `model`, `kind` | Monotonic counter since the collector started, used for the hourly chart |
| `collector_errors_total` | `source` | Cumulative read failures per source; persisted in `~/.local/state/quota-dashboard/collector-state.json` so a restart does not reset the counter |

`window` is one of `5h`, `weekly`, `monthly`, `spend`.

**Quotas are not summed across hosts.** They are account level, so each window
takes the newest observation from any host. Token/cost counters from OTel are
per host and can be summed, which is why `host_name` is always attached.

**An observation stands until its window resets.** Codex is only read from its
own logs and the Claude token expires when Claude Code is idle, so a tool that
ran out of quota also stops being observed. Usage does not go down before the
reset, so the last value stays listed until then, however old it is; the `経過`
column and `age_seconds` show the age. After the reset the old value says
nothing, so it only counts while it is under six hours old. A quota that the
provider resets early keeps its old value until the tool runs again.

## API

`quota-api` answers a single JSON snapshot for scripts and agents:

```sh
curl -s https://harbor01.<tailnet>.ts.net:3371/quota | jq .
```

```json
{
  "generated_at": "2026-11-25T00:01:27Z",
  "quotas": [
    {"service": "claude_code", "window": "weekly", "scope": null,
     "used_percent": 4.0, "resets_at": 1795820399,
     "elapsed_percent": 57.8, "overage_points": -53.8, "age_seconds": 59}
  ],
  "tokens": {"windows": ["1d", "7d"],
             "rows": [{"service": "pi", "provider": "opencode-go",
                       "model": "deepseek-v4.1-flash", "tokens_1d": 5535507,
                       "tokens_7d": 77587907}]}
}
```

It reuses the dashboard's rules (newest observation across hosts, kept until
the window resets, `elapsed_percent` from the window length). Prometheus is
published on harbor01's `127.0.0.1:9090` for it, and the API is loopback-only
plus `tailscale serve --https=3371`.

## Dashboard panels

1. One table per service/window: usage as a bar, the points by which usage is ahead of the elapsed window (`超過`; positive means burning faster than the clock), the countdown, the absolute reset time, and how long ago the data was observed. Rows are sorted by service, window, and scope, never by value, so the order does not jump between refreshes.
2. Trends: weekly and five-hour usage.
3. Token totals for the last 24h and 7d, a breakdown table by tool, provider and model, and an hourly chart.
4. Health: collection errors per source.

## Tokens

Claude Code, Codex, Pi, and the DeepSeek harness write per-request token
counts to their own JSONL logs.
The collector reads only the bytes it has not seen yet, keyed by file offset in
the state file, and stores hourly buckets for the last eight days.

On first sight of a file it counts up to a week of history, so the 24h/7d
numbers are populated from the start. A brand-new file starts at its end.

Each record is attributed to a provider and model: Claude messages carry it in
`message.model` (provider `anthropic`), Codex takes the provider from
`session_meta` and the model from the latest `turn_context`, and Pi messages
carry both. The dashboard sums the per-host series by service/provider/model,
so the breakdown covers both machines.

### DeepSeek harness

The harness (forge01 only) keeps one directory per session and writes
Zstandard-framed JSONL, one frame per append; Python 3.14's
`compression.zstd` reads it without extra dependencies. Usage comes from
`assistant/message` and `compaction/summary` events plus the last usage chunk
of failed `assistant/attempt` streams, attributed to the route in the latest
`request/context` (compaction names its own).

Forked sessions (bot turns, subagents) start with a copy of their ancestor's
events up to the last `session/end-seed` tagged `inherited`. That prefix is
already counted in the ancestor's log and is skipped; on forge01 it is over
90% of all usage records, so counting it would inflate totals many times
over.

Progress per session is the byte offset of the last complete frame plus the
newest `seq` and event time. Normally only new frames are decoded and a torn
final frame waits for the next pass. If the tail cannot be decoded (the
harness rewrites a torn tail after a crash), the whole log is reread and
filtered by `seq`; a new format generation, which may renumber events, is
filtered by event time.

Window sums are computed in the collector rather than with `increase()`:
PromQL extrapolates to the requested range, which inflates a 24h sum when only
minutes of samples exist. The hourly chart does use the counter, so its first
hour is sparse.

## Operating

- The collector runs from launchd (`quota-collector`) in the `gui` domain on
  remilis and forge01 so it can read the login Keychain, and loops every 60 s.
  It posts to `http://harbor01:43180/v1/metrics`.
- The stack runs as `podman-otel-lgtm.service` on harbor01, declared in
  `nixos/otel-lgtm` and enabled by `hosts/harbor01/otel-lgtm`. The service pulls
  the pinned image and mounts the data directory, dashboard folder, and
  provisioning file into the container.
- Data lives in `/var/lib/otel-lgtm/data` on harbor01 (mounted at `/data`) with
  90-day Prometheus retention. Removing that directory deletes history.
- The image tag is pinned in `services.otelLgtm.image`; bump it deliberately.
- The quota API runs as `quota-api.service` on harbor01 and is republished by
  `tailscale-serve-quota-api.service` on host HTTPS port 3371. The unit is
  `PartOf` `tailscale-serve.service`, because `serve set-config --all` replaces
  the host's other Serve entries.
- Dashboards are provisioned from `dashboards/dashboard.json` (
  `provider.yaml` registers the folder). UI edits are not persisted.

### Migrating from forge01

Run this on remilis after applying the configuration that removes the stack
from forge01 and adds it to harbor01. The script stops both containers, copies
`~/.local/share/quota-dashboard/data` from forge01 to
`/var/lib/otel-lgtm/data` on harbor01, fixes root ownership for the rootful
Podman container, and starts harbor01's service.

```sh
bash scripts/setup/migrate-otel-lgtm.sh
```

The old directory on forge01 is left in place; remove it after checking that
Grafana and the API show the migrated history. Remove the old Serve entries
there too if they remain:

```sh
tailscale serve --https=3370 off
tailscale serve --https=3371 off
```

### Manual check

```sh
# Collect once and print nothing on success (non-zero if the POST fails)
QUOTA_ENDPOINT=http://harbor01:43180/v1/metrics QUOTA_HOST=remilis \
  python3 home/quota-dashboard/collector.py --once

# Inspect what arrived (run on harbor01)
curl -s --get http://localhost:3370/api/datasources/uid/prometheus/resources/api/v1/query \
  --data-urlencode 'query=max by (service, window) (quota_used_percent)'
curl -s http://127.0.0.1:3371/quota | jq .
```

## Known gaps

- Codex and Claude Code request logs may be pruned by the tools themselves;
  token counts only cover what is still on disk (up to a week).
- Token counts are tokens processed, so cached input is counted each turn and
  totals are much larger than billable tokens. The breakdown table and the API
  report the cached share (`kind="cache_read"`) separately. `CLAUDE_CODE_ENABLE_TELEMETRY`
  plus cumulative temporality and Codex's `[otel]` tables are the next step.
- DeepSeek harness session-title requests log no usage and are not counted.
  Its Codex and Claude Code subagents run as ephemeral threads or with
  `persistSession: false`, so their tokens appear in neither tool's logs; the
  account-level quotas still include them.
- The Claude OAuth usage endpoint and the OpenCode Go usage endpoint are not
  documented public APIs; a change on their side shows up as a stale value and
  a rising `collector_errors_total`.
- OpenCode's endpoint sits behind a bot filter that rejects urllib's default
  User-Agent, so the collector sends its own.
- Monthly window length is assumed to be 30 days except for Ollama, which
  reports its billing period, so a monthly pace can be a day or two off.
- Fireworks's prepaid credit balance and spend ledger are not collected; the
  Nexus plan's monthly allowance is the quota, and per-model usage comes from
  the token logs.
