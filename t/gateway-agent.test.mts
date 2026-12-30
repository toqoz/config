import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import { mkdtempSync, mkdirSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import test from 'node:test';

test('gateway-agent requires enrollment and selects a subscription for each CLI', t => {
  const home = mkdtempSync(join(tmpdir(), 'gateway-agent-'));
  t.after(() => rmSync(home, { recursive: true, force: true }));
  const probe = join(home, 'probe');
  writeFileSync(probe, '#!/bin/sh\nprintf "%s\\n" "$HTTPS_PROXY" "${ANTHROPIC_API_KEY-unset}" "$ANTHROPIC_AUTH_TOKEN" "$HARBOR01_CODEX_TOKEN" "$@"\n', { mode: 0o755 });
  const script = readFileSync(new URL('../home/github-gateway/agent.sh', import.meta.url), 'utf8')
    .replace('@claude@', probe).replace('@codex@', probe);
  const run = (cli: string) => spawnSync('bash', ['-c', script, '--', cli, 'two words'], {
    env: { HOME: home, PATH: process.env.PATH, ANTHROPIC_API_KEY: 'unused' }, encoding: 'utf8',
  });
  assert.notEqual(run('codex').status, 0);
  for (const [dir, file] of [['.config/clawpatrol', 'wg.conf'], ['.local/state/github-gateway', 'ca-bundle.crt']]) {
    mkdirSync(join(home, dir), { recursive: true });
    writeFileSync(join(home, dir, file), 'fixture');
  }
  const claude = run('claude');
  assert.equal(claude.status, 0, claude.stderr);
  assert.deepEqual(claude.stdout.trimEnd().split('\n'), [
    'http://127.0.0.1:3781', 'unset', 'PH_claude_subscription', '', 'two words',
  ]);
  const codex = run('codex');
  assert.equal(codex.status, 0, codex.stderr);
  assert.match(codex.stdout, /PH_codex_subscription/);
  assert.match(codex.stdout, /https:\/\/chatgpt\.com\/backend-api\/codex/);
  assert.match(codex.stdout, /two words\n$/);
});
