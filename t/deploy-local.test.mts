// Exercise the local deploy client and the job it starts together: a stub
// `sudo` plays launchd by starting the real job script in the background.
import { strict as assert } from 'node:assert';
import { spawnSync } from 'node:child_process';
import { chmodSync, existsSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { test } from 'node:test';

const client = fileURLToPath(new URL('../scripts/deploy-local.sh', import.meta.url));
const job = fileURLToPath(new URL('../scripts/nix-deploy-run.sh', import.meta.url));
const label = 'net.toqoz.nix-deploy';
const revision = '0123456789abcdef0123456789abcdef01234567';

interface Options {
  fullDiskAccess?: boolean;
  rebuild?: string;
  git?: string;
  sudo?: string;
  previousLog?: string;
  applied?: string;
}

function withMac(options: Options, fn: (mac: { dir: string; recorded: string; deploy: () => ReturnType<typeof spawnSync> }) => void) {
  const dir = mkdtempSync(join(tmpdir(), 'deploy-local-'));
  const log = join(dir, 'nix-deploy.log');
  const stub = (name: string, body: string) => {
    writeFileSync(join(dir, name), `#!/usr/bin/env bash\n${body}\n`);
    chmodSync(join(dir, name), 0o755);
  };
  const recorded = join(dir, 'revision');
  stub('git', options.git ?? `
    echo "git $*" >>"$STUB_DIR/calls"
    case "$1" in
      ls-remote) printf '${revision}\\trefs/heads/main\\n' ;;
      --no-pager) echo "0123456 feat: something new" ;;
    esac`);
  stub('darwin-rebuild', options.rebuild ?? 'echo "rebuild $*"');
  stub('sudo', options.sudo ?? `
    echo "sudo $*" >>"$STUB_DIR/calls"
    nohup bash "$JOB" "$STUB_DIR/git" toqoz/config main remilis >/dev/null 2>&1 &`);
  const probe = join(dir, 'TCC.db');
  if (options.fullDiskAccess !== false) writeFileSync(probe, 'SQLite');
  if (options.previousLog !== undefined) writeFileSync(log, options.previousLog);
  if (options.applied !== undefined) writeFileSync(recorded, `${options.applied}\n`);
  try {
    fn({
      dir,
      recorded,
      deploy: () => spawnSync('bash', [client, dir], {
        encoding: 'utf8',
        timeout: 30_000,
        env: {
          ...process.env,
          PATH: `${dir}:${process.env.PATH}`,
          STUB_DIR: dir,
          JOB: job,
          NIX_DEPLOY_LOG: log,
          NIX_DEPLOY_REVISION: recorded,
          DEPLOY_LABEL: label,
          DEPLOY_LOG: log,
          DEPLOY_REVISION: recorded,
          DEPLOY_REPO: 'toqoz/config',
          DEPLOY_BRANCH: 'main',
          NIX_DEPLOY_REBUILD: join(dir, 'darwin-rebuild'),
          NIX_DEPLOY_FDA_PROBE: probe,
          NIX_DEPLOY_LAUNCHER: '/Library/PrivilegedHelperTools/net.toqoz.nix-deploy',
          DEPLOY_INTERVAL: '0.1',
          DEPLOY_START_TIMEOUT: '2',
          DEPLOY_TIMEOUT: '10',
        },
      }),
    });
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
}

test('starts the job through sudo, follows its log, and applies the resolved revision', () => {
  withMac({ rebuild: 'echo "rebuild $*"; sleep 0.3; echo "activating"' }, ({ dir, recorded, deploy }) => {
    const result = deploy();
    assert.equal(result.status, 0, String(result.stderr));
    const lines = String(result.stdout).trimEnd().split('\n');
    assert.equal(lines[0], 'No earlier deploy is recorded on this Mac.');
    assert.match(lines[1], /^nix-deploy: started /);
    assert.deepEqual(lines.slice(2), [
      `nix-deploy: switching remilis to toqoz/config@${revision}`,
      `rebuild switch --flake github:toqoz/config/${revision}#remilis`,
      'activating',
      'nix-deploy: finished exit=0',
    ]);
    const calls = readFileSync(join(dir, 'calls'), 'utf8').split('\n');
    // -k forces Touch ID or a password instead of reusing a cached credential.
    assert.deepEqual(calls.filter((line) => line.startsWith('sudo ')), [
      `sudo -k /bin/launchctl kickstart system/${label}`,
    ]);
    assert.ok(calls.includes(`git -C ${dir} pull --ff-only`));
    assert.equal(readFileSync(recorded, 'utf8'), `${revision}\n`);
  });
});

test('returns the status of a failed switch', () => {
  withMac({ rebuild: 'echo "error: build failed"; exit 3', applied: 'previous' }, ({ recorded, deploy }) => {
    const result = deploy();
    assert.equal(result.status, 3, String(result.stderr));
    assert.equal(readFileSync(recorded, 'utf8'), 'previous\n');
    assert.match(String(result.stdout), /error: build failed\nnix-deploy: finished exit=3\n$/);
  });
});

test('lists what is new since the recorded revision', () => {
  const applied = 'fedcba9876543210fedcba9876543210fedcba98';
  withMac({ applied }, ({ dir, deploy }) => {
    const result = deploy();
    assert.equal(result.status, 0, String(result.stderr));
    assert.match(String(result.stdout), /^Changes since the last deploy:\n0123456 feat: something new\nnix-deploy: started /);
    assert.ok(readFileSync(join(dir, 'calls'), 'utf8').includes(`git --no-pager log --oneline ${applied}..FETCH_HEAD\n`));
  });
});

test('does not mistake the log of the previous deploy for the new one', () => {
  const previousLog = 'nix-deploy: started 2026-01-01T00:00:00Z pid=1\nold\nnix-deploy: finished exit=0\n';
  withMac({ previousLog, rebuild: 'sleep 0.3; exit 4' }, ({ deploy }) => {
    assert.equal(deploy().status, 4);
  });
  withMac({ previousLog, sudo: 'exit 0' }, ({ deploy }) => {
    const result = deploy();
    assert.equal(result.status, 1);
    assert.doesNotMatch(String(result.stdout), /nix-deploy:/);
    assert.match(String(result.stderr), /no new deploy started/);
  });
});

test('deploys with a warning when the checkout cannot be updated', () => {
  const git = `
    case "$1" in
      ls-remote) printf '${revision}\\trefs/heads/main\\n' ;;
      -C) echo "fatal: Not possible to fast-forward, aborting." >&2; exit 128 ;;
    esac`;
  withMac({ git }, ({ deploy }) => {
    const result = deploy();
    assert.equal(result.status, 0, String(result.stderr));
    assert.match(String(result.stderr), /warning: could not update .*; settings linked into it stay as they are/);
  });
});

test('does not switch when the branch cannot be resolved', () => {
  const git = 'case "$1" in ls-remote) echo "fatal: unable to access" >&2; exit 128 ;; esac';
  withMac({ git, rebuild: 'touch "$STUB_DIR/rebuilt"' }, ({ dir, deploy }) => {
    const result = deploy();
    assert.equal(result.status, 1);
    assert.match(String(result.stdout), /could not resolve main of toqoz\/config\nnix-deploy: finished exit=1\n$/);
    assert.equal(existsSync(join(dir, 'rebuilt')), false);
  });
});

test('does not switch without Full Disk Access, and says what to approve', () => {
  withMac({ fullDiskAccess: false, rebuild: 'touch "$STUB_DIR/rebuilt"' }, ({ dir, deploy }) => {
    const result = deploy();
    assert.equal(result.status, 1);
    assert.match(
      String(result.stdout),
      /Full Disk Access and add \/Library\/PrivilegedHelperTools\/net\.toqoz\.nix-deploy\nnix-deploy: finished exit=1\n$/,
    );
    assert.equal(existsSync(join(dir, 'rebuilt')), false);
  });
});
