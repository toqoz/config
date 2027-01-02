import { strict as assert } from 'node:assert';
import { spawnSync } from 'node:child_process';
import { chmodSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { test } from 'node:test';

const script = fileURLToPath(new URL('../scripts/open-nix-deploy-fda.sh', import.meta.url));

function withHarness(fn: (bin: string, log: string, launcher: string) => void) {
  const dir = mkdtempSync(join(tmpdir(), 'open-nix-deploy-fda-'));
  try {
    const bin = join(dir, 'bin');
    const log = join(dir, 'open.log');
    const launcher = join(dir, 'net.toqoz.nix-deploy');
    spawnSync('mkdir', [bin]);
    writeFileSync(join(bin, 'open'), `#!/bin/sh\nprintf '%s\\n' "$*" >> ${JSON.stringify(log)}\n`);
    chmodSync(join(bin, 'open'), 0o755);
    fn(bin, log, launcher);
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
}

test('reveals the launcher in Finder and opens Full Disk Access settings', () => {
  withHarness((bin, log, launcher) => {
    writeFileSync(launcher, '');
    chmodSync(launcher, 0o755);

    const result = spawnSync('bash', [script], {
      encoding: 'utf8',
      env: { ...process.env, PATH: `${bin}:/usr/bin:/bin`, NIX_DEPLOY_LAUNCHER: launcher },
    });
    assert.equal(result.status, 0, result.stderr);
    assert.deepEqual(readFileSync(log, 'utf8').trim().split('\n'), [
      `-R ${launcher}`,
      'x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles',
    ]);
    assert.match(result.stdout, /Full Disk Access/);
  });
});

test('fails without opening anything when the launcher is missing', () => {
  withHarness((bin, log, launcher) => {
    const result = spawnSync('bash', [script], {
      encoding: 'utf8',
      env: { ...process.env, PATH: `${bin}:/usr/bin:/bin`, NIX_DEPLOY_LAUNCHER: launcher },
    });
    assert.equal(result.status, 1);
    assert.match(result.stderr, /is not installed/);
    assert.throws(() => readFileSync(log, 'utf8'));
  });
});
