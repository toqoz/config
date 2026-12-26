// Exercise the deploy client and the job it starts together: a stub `ssh` runs
// the remote commands locally, and a stub `sudo` plays launchd by starting the
// real job script in the background.
import { strict as assert } from 'node:assert';
import { spawnSync } from 'node:child_process';
import { chmodSync, existsSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { test } from 'node:test';

const client = fileURLToPath(new URL('../scripts/deploy-darwin.sh', import.meta.url));
const job = fileURLToPath(new URL('../scripts/nix-deploy-run.sh', import.meta.url));
const launcher = fileURLToPath(new URL('../darwin/deploy/launcher.c', import.meta.url));
const label = 'net.toqoz.nix-deploy';
const revision = '0123456789abcdef0123456789abcdef01234567';

interface Options {
  fullDiskAccess?: boolean;
  rebuild?: string;
  git?: string;
  sudo?: string;
  ssh?: string;
  previousLog?: string;
  applied?: string;
}

function withHost(options: Options, fn: (host: { dir: string; recorded: string; deploy: () => ReturnType<typeof spawnSync> }) => void) {
  const dir = mkdtempSync(join(tmpdir(), 'deploy-darwin-'));
  const log = join(dir, 'nix-deploy.log');
  const stub = (name: string, body: string) => {
    writeFileSync(join(dir, name), `#!/usr/bin/env bash\n${body}\n`);
    chmodSync(join(dir, name), 0o755);
  };
  const recorded = join(dir, 'revision');
  // The client, the checkout on the target, and the job all share this stub.
  stub('git', options.git ?? `
    echo "git $*" >>"$STUB_DIR/calls"
    case "$1" in
      ls-remote) printf '${revision}\\trefs/heads/main\\n' ;;
      --no-pager) echo "0123456 feat: something new" ;;
    esac`);
  stub('darwin-rebuild', options.rebuild ?? 'echo "rebuild $*"');
  stub('sudo', options.sudo ?? `
    echo "sudo $*" >>"$STUB_DIR/calls"
    nohup bash "$JOB" "$STUB_DIR/git" toqoz/config main forge01 >/dev/null 2>&1 &`);
  stub('ssh', options.ssh ?? `
    while [ "$1" = -o ]; do shift 2; done
    echo "target $1" >>"$STUB_DIR/calls"
    shift
    exec bash -c "$*"`);
  const probe = join(dir, 'TCC.db');
  if (options.fullDiskAccess !== false) writeFileSync(probe, 'SQLite');
  if (options.previousLog !== undefined) writeFileSync(log, options.previousLog);
  if (options.applied !== undefined) writeFileSync(recorded, `${options.applied}\n`);
  try {
    fn({
      dir,
      recorded,
      deploy: () => spawnSync('bash', [client, 'deploy@forge01', 'agent@forge01'], {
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
          DEPLOY_CHECKOUT: 'src/config',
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

test('starts only the job, follows its log, and applies the resolved revision', () => {
  withHost({ rebuild: 'echo "rebuild $*"; sleep 0.3; echo "activating"' }, ({ dir, recorded, deploy }) => {
    const result = deploy();
    assert.equal(result.status, 0, String(result.stderr));
    const lines = String(result.stdout).trimEnd().split('\n');
    assert.equal(lines[0], 'No earlier deploy is recorded on deploy@forge01.');
    assert.match(lines[1], /^nix-deploy: started /);
    assert.deepEqual(lines.slice(2), [
      `nix-deploy: switching forge01 to toqoz/config@${revision}`,
      `rebuild switch --flake github:toqoz/config/${revision}#forge01`,
      'activating',
      'nix-deploy: finished exit=0',
    ]);
    const calls = readFileSync(join(dir, 'calls'), 'utf8').split('\n');
    assert.deepEqual(calls.filter((line) => line.startsWith('sudo ')), [
      `sudo -n /bin/launchctl kickstart system/${label}`,
    ]);
    // Only the checkout is updated as the account that owns it.
    assert.equal(calls[calls.indexOf('git -C src/config pull --ff-only') - 1], 'target agent@forge01');
    assert.equal(calls.filter((line) => line === 'target agent@forge01').length, 1);
    assert.equal(calls[calls.indexOf(`sudo -n /bin/launchctl kickstart system/${label}`) - 1], 'target deploy@forge01');
    assert.equal(readFileSync(recorded, 'utf8'), `${revision}\n`);
  });
});

test('returns the status of a failed switch', () => {
  withHost({ rebuild: 'echo "error: build failed"; exit 3', applied: 'previous' }, ({ recorded, deploy }) => {
    const result = deploy();
    assert.equal(result.status, 3, String(result.stderr));
    assert.equal(readFileSync(recorded, 'utf8'), 'previous\n');
    assert.match(String(result.stdout), /error: build failed\nnix-deploy: finished exit=3\n$/);
  });
});

test('lists what is new since the recorded revision, and still deploys when it cannot', () => {
  const applied = 'fedcba9876543210fedcba9876543210fedcba98';
  withHost({ applied }, ({ dir, deploy }) => {
    const result = deploy();
    assert.equal(result.status, 0, String(result.stderr));
    assert.match(String(result.stdout), /^Changes since the last deploy:\n0123456 feat: something new\nnix-deploy: started /);
    assert.ok(readFileSync(join(dir, 'calls'), 'utf8').includes(`git --no-pager log --oneline ${applied}..FETCH_HEAD\n`));
  });
  const git = `
    case "$1" in
      ls-remote) printf '${revision}\\trefs/heads/main\\n' ;;
      fetch) exit 128 ;;
    esac`;
  withHost({ applied, git }, ({ deploy }) => {
    const result = deploy();
    assert.equal(result.status, 0, String(result.stderr));
    assert.match(String(result.stdout), new RegExp(`^Cannot list the changes since ${applied} from this directory\\.\n`));
  });
});

test('does not mistake the log of the previous deploy for the new one', () => {
  const previousLog = 'nix-deploy: started 2026-01-01T00:00:00Z pid=1\nold\nnix-deploy: finished exit=0\n';
  withHost({ previousLog, rebuild: 'sleep 0.3; exit 4' }, ({ deploy }) => {
    const result = deploy();
    assert.equal(result.status, 4, String(result.stderr));
    assert.doesNotMatch(String(result.stdout), /old/);
  });
  withHost({ previousLog, sudo: 'exit 0' }, ({ deploy }) => {
    const result = deploy();
    assert.equal(result.status, 1);
    assert.doesNotMatch(String(result.stdout), /nix-deploy:/);
    assert.match(String(result.stderr), /no new deploy started/);
  });
});

test('keeps following after the connection drops during the switch', () => {
  const ssh = `
    while [ "$1" = -o ]; do shift 2; done
    shift
    if [ -e "$STUB_DIR/offline" ]; then exit 255; fi
    exec bash -c "$*"`;
  const rebuild = 'echo before; touch "$STUB_DIR/offline"; sleep 0.5; rm "$STUB_DIR/offline"; echo after';
  withHost({ ssh, rebuild }, ({ deploy }) => {
    const result = deploy();
    assert.equal(result.status, 0, String(result.stderr));
    assert.match(String(result.stdout), /\nbefore\nafter\nnix-deploy: finished exit=0\n$/);
  });
});

test('deploys with a warning when the checkout cannot be updated', () => {
  const git = `
    case "$1" in
      ls-remote) printf '${revision}\\trefs/heads/main\\n' ;;
      *) echo "fatal: Not possible to fast-forward, aborting." >&2; exit 128 ;;
    esac`;
  withHost({ git }, ({ deploy }) => {
    const result = deploy();
    assert.equal(result.status, 0, String(result.stderr));
    assert.match(String(result.stderr), /warning: could not update src\/config on agent@forge01;/);
  });
});

test('does not switch when the branch cannot be resolved', () => {
  const git = 'case "$1" in ls-remote) echo "fatal: unable to access" >&2; exit 128 ;; esac';
  withHost({ git, rebuild: 'touch "$STUB_DIR/rebuilt"' }, ({ dir, deploy }) => {
    const result = deploy();
    assert.equal(result.status, 1);
    assert.match(String(result.stdout), /could not resolve main of toqoz\/config\nnix-deploy: finished exit=1\n$/);
    assert.equal(existsSync(join(dir, 'rebuilt')), false);
  });
});

test('does not switch without Full Disk Access, and says what to approve', () => {
  withHost({ fullDiskAccess: false, rebuild: 'touch "$STUB_DIR/rebuilt"' }, ({ dir, deploy }) => {
    const result = deploy();
    assert.equal(result.status, 1);
    assert.match(
      String(result.stdout),
      /Full Disk Access and add \/Library\/PrivilegedHelperTools\/net\.toqoz\.nix-deploy\nnix-deploy: finished exit=1\n$/,
    );
    assert.equal(existsSync(join(dir, 'rebuilt')), false);
  });
});

test('the launcher stays the parent of the job and returns its status', { skip: spawnSync('cc', ['--version']).status !== 0 }, () => {
  const dir = mkdtempSync(join(tmpdir(), 'nix-deploy-launcher-'));
  try {
    const run = join(dir, 'run');
    const binary = join(dir, 'launcher');
    writeFileSync(run, 'ps -o comm= -p "$PPID"\nexit 7\n');
    const build = spawnSync('cc', ['-Wall', '-Wextra', '-Werror', `-DNIX_DEPLOY_RUN="${run}"`, '-o', binary, launcher], { encoding: 'utf8' });
    assert.equal(build.status, 0, build.stderr);
    const result = spawnSync(binary, ['ignored'], { encoding: 'utf8' });
    assert.equal(result.status, 7, result.stderr);
    assert.match(result.stdout, /launcher\n$/);
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
});

test('stops before starting the job when the target is unreachable', () => {
  withHost({ ssh: 'exit 255' }, ({ dir, deploy }) => {
    assert.notEqual(deploy().status, 0);
    assert.equal(existsSync(join(dir, 'calls')), false);
  });
});
