import { strict as assert } from 'node:assert';
import { spawnSync } from 'node:child_process';
import { chmodSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { test } from 'node:test';

const script = (name: string) => fileURLToPath(new URL(`../scripts/setup/${name}`, import.meta.url));

function withDir(fn: (dir: string) => void) {
  const dir = mkdtempSync(join(tmpdir(), 'setup-scripts-'));
  try {
    fn(dir);
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
}

function stub(dir: string, name: string, body: string) {
  const path = join(dir, name);
  writeFileSync(path, `#!/bin/bash\n${body}\n`);
  chmodSync(path, 0o755);
}

function run(name: string, dir: string, env: Record<string, string> = {}) {
  return spawnSync('bash', [script(name)], {
    encoding: 'utf8',
    env: {
      PATH: `${dir}:/usr/bin:/bin`,
      STUB_DIR: dir,
      ...env,
    },
  });
}

function calls(dir: string): string {
  return readFileSync(join(dir, 'calls'), 'utf8');
}

test('xcode-clt installs only when the selected developer directory lacks git', () => {
  withDir((dir) => {
    stub(dir, 'xcode-select', 'echo "xcode-select $*" >>"$STUB_DIR/calls"\nif [ "$1" = -p ]; then echo "$DEV_DIR"; fi');

    const missing = run('xcode-clt.sh', dir, { DEV_DIR: '' });
    assert.equal(missing.status, 0, missing.stderr);
    assert.match(calls(dir), /xcode-select --install/);
  });

  withDir((dir) => {
    const developer = join(dir, 'Developer');
    mkdirSync(join(developer, 'usr/bin'), { recursive: true });
    writeFileSync(join(developer, 'usr/bin/git'), '');
    chmodSync(join(developer, 'usr/bin/git'), 0o755);
    stub(dir, 'xcode-select', 'echo "xcode-select $*" >>"$STUB_DIR/calls"\nif [ "$1" = -p ]; then echo "$DEV_DIR"; fi');

    const installed = run('xcode-clt.sh', dir, { DEV_DIR: developer });
    assert.equal(installed.status, 0, installed.stderr);
    assert.doesNotMatch(calls(dir), /--install/);
    assert.match(installed.stdout, /already available/);
  });
});

test('homebrew installs into a missing prefix and reports an existing one', () => {
  withDir((dir) => {
    const prefix = join(dir, 'homebrew');
    stub(dir, 'curl', 'mkdir -p "$HOMEBREW_PREFIX/bin"\nprintf \'#!/bin/bash\\necho Homebrew-test\\n\' >"$HOMEBREW_PREFIX/bin/brew"\nchmod +x "$HOMEBREW_PREFIX/bin/brew"');

    const installed = run('homebrew.sh', dir, { HOMEBREW_PREFIX: prefix });
    assert.equal(installed.status, 0, installed.stderr);
    assert.match(installed.stdout, /Homebrew-test/);
  });

  withDir((dir) => {
    const prefix = join(dir, 'homebrew');
    mkdirSync(join(prefix, 'bin'), { recursive: true });
    stub(dir, 'curl', 'echo curl-called >>"$STUB_DIR/calls"');
    writeFileSync(join(prefix, 'bin/brew'), '#!/bin/bash\necho Homebrew-existing\n');
    chmodSync(join(prefix, 'bin/brew'), 0o755);

    const existing = run('homebrew.sh', dir, { HOMEBREW_PREFIX: prefix });
    assert.equal(existing.status, 0, existing.stderr);
    assert.match(existing.stdout, /already installed/);
    assert.match(existing.stdout, /Homebrew-existing/);
  });
});

test('xcode opens the App Store when missing and configures an installed app', () => {
  withDir((dir) => {
    stub(dir, 'open', 'echo "open $*" >>"$STUB_DIR/calls"');
    stub(dir, 'sudo', 'echo "sudo $*" >>"$STUB_DIR/calls"');
    stub(dir, 'xcodebuild', 'echo "xcodebuild $*" >>"$STUB_DIR/calls"');
    stub(dir, 'xcode-select', 'echo "xcode-select $*" >>"$STUB_DIR/calls"');

    const missing = run('xcode.sh', dir, { XCODE_APP: join(dir, 'Xcode.app') });
    assert.equal(missing.status, 0, missing.stderr);
    assert.match(calls(dir), /open macappstores:\/\/itunes\.apple\.com\/app\/id497799835/);
    assert.doesNotMatch(calls(dir), /sudo|xcrun|xcodebuild/);
  });

  withDir((dir) => {
    const app = join(dir, 'Xcode.app');
    mkdirSync(join(app, 'Contents/Developer'), { recursive: true });
    stub(dir, 'open', 'echo "open $*" >>"$STUB_DIR/calls"');
    stub(dir, 'sudo', 'echo "sudo $*" >>"$STUB_DIR/calls"');
    stub(dir, 'xcodebuild', 'echo "xcodebuild $*" >>"$STUB_DIR/calls"');
    stub(dir, 'xcode-select', 'echo "xcode-select $*" >>"$STUB_DIR/calls"');

    const installed = run('xcode.sh', dir, { XCODE_APP: app });
    assert.equal(installed.status, 0, installed.stderr);
    const log = calls(dir);
    assert.doesNotMatch(log, /open /);
    assert.match(log, new RegExp(`sudo xcode-select -s ${app}/Contents/Developer`));
    assert.match(log, /sudo xcodebuild -license accept/);
    assert.match(log, /sudo xcodebuild -runFirstLaunch/);
    assert.match(log, /xcodebuild -downloadPlatform iOS/);
  });
});

test('nix installs with flakes only when nix is missing', () => {
  withDir((dir) => {
    stub(dir, 'curl', 'echo "installer $*" >>"$STUB_DIR/calls"\necho "echo installer-body"');
    stub(dir, 'sh', 'cat >/dev/null\necho "sh $*" >>"$STUB_DIR/calls"');

    const missing = run('nix.sh', dir);
    assert.equal(missing.status, 0, missing.stderr);
    assert.match(calls(dir), /installer -sSfL https:\/\/artifacts\.nixos\.org\/nix-installer/);
    assert.match(calls(dir), /sh -s -- install --enable-flakes/);
    assert.match(missing.stdout, /nix-daemon\.sh/);
  });

  withDir((dir) => {
    stub(dir, 'nix', 'true');
    stub(dir, 'curl', 'echo curl-called >>"$STUB_DIR/calls"');
    stub(dir, 'sh', 'echo sh-called >>"$STUB_DIR/calls"');

    const existing = run('nix.sh', dir);
    assert.equal(existing.status, 0, existing.stderr);
    assert.match(existing.stdout, /already installed/);
  });
});

test('otel-lgtm migration stops both containers, copies through staging, and fixes ownership', () => {
  withDir((dir) => {
    stub(dir, 'ssh', 'echo "ssh $*" >>"$STUB_DIR/calls"');
    stub(dir, 'rsync', 'echo "rsync $*" >>"$STUB_DIR/calls"');

    const result = run('migrate-otel-lgtm.sh', dir);
    assert.equal(result.status, 0, result.stderr);
    const log = calls(dir);
    assert.match(log, /ssh agent@forge01 DOCKER_HOST=.* docker rm -f quota-otel-lgtm/);
    assert.match(log, /ssh -t nixos@harbor01 sudo systemctl stop podman-otel-lgtm\.service/);
    assert.match(log, /rsync -a --delete agent@forge01:\/Users\/agent\/\.local\/share\/quota-dashboard\/data\//);
    assert.match(log, /ssh nixos@harbor01 rm -rf \/tmp\/otel-lgtm-migration/);
    assert.match(log, /rsync -a --delete .* nixos@harbor01:\/tmp\/otel-lgtm-migration\//);
    assert.match(log, /sudo install -d -m 0700 -o root -g root \/var\/lib\/otel-lgtm\/data/);
    assert.match(log, /sudo chown -R root:root \/var\/lib\/otel-lgtm\/data/);
    assert.match(log, /sudo systemctl start podman-otel-lgtm\.service/);
  });
});
