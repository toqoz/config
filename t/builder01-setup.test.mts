import { strict as assert } from 'node:assert';
import { spawnSync } from 'node:child_process';
import { chmodSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { test } from 'node:test';

const script = (name: string) => fileURLToPath(new URL(`../hosts/builder01/scripts/${name}`, import.meta.url));

function withDir(fn: (dir: string) => void) {
  const dir = mkdtempSync(join(tmpdir(), 'builder01-setup-'));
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

function run(dir: string, name: string, args: string[], env: Record<string, string> = {}) {
  return spawnSync('bash', [script(name), ...args], {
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

test('accounts creates missing accounts, hides runner/deploy, and grants controller a token', () => {
  withDir((dir) => {
    stub(dir, 'sudo', 'echo "sudo $*" >>"$STUB_DIR/calls"\nexec "$@"');
    stub(dir, 'id', 'echo "id $*" >>"$STUB_DIR/calls"\nexit 1');
    stub(dir, 'sysadminctl', 'echo "sysadminctl $*" >>"$STUB_DIR/calls"');
    stub(dir, 'dscl', 'echo "dscl $*" >>"$STUB_DIR/calls"\ncase "$*" in *" -read "*) exit 1 ;; esac');
    stub(dir, 'fdesetup', 'echo "fdesetup $*" >>"$STUB_DIR/calls"');

    const result = run(dir, 'accounts.sh', []);
    assert.equal(result.status, 0, result.stderr);
    const log = calls(dir);
    assert.match(log, /sudo sysadminctl -addUser controller -fullName GitHub Actions controller -password - -adminUser steward -adminPassword -/);
    assert.match(log, /sudo sysadminctl -addUser runner -fullName GitHub Actions runner -password -/);
    assert.match(log, /sudo sysadminctl -addUser deploy -fullName Nix deploy -home \/var\/empty -shell \/bin\/sh -password -/);
    assert.match(log, /sudo dscl \. -create \/Users\/runner IsHidden 1/);
    assert.match(log, /sudo dscl \. -create \/Users\/deploy IsHidden 1/);
    assert.match(log, /sudo sysadminctl -secureTokenOn controller -password - -adminUser steward -adminPassword -/);
  });
});

test('accounts leaves existing accounts and an existing secure token alone', () => {
  withDir((dir) => {
    stub(dir, 'sudo', 'echo "sudo $*" >>"$STUB_DIR/calls"\nexec "$@"');
    stub(dir, 'id', 'exit 0');
    stub(dir, 'sysadminctl', 'echo "sysadminctl $*" >>"$STUB_DIR/calls"');
    stub(dir, 'dscl', 'exit 0');
    stub(dir, 'fdesetup', 'echo "controller,1234-5678"');

    const result = run(dir, 'accounts.sh', []);
    assert.equal(result.status, 0, result.stderr);
    const log = calls(dir);
    assert.doesNotMatch(log, /-addUser/);
    assert.doesNotMatch(log, /-create/);
    assert.doesNotMatch(log, /secureTokenOn/);
  });
});

test('app-setup registers the GitHub App from remilis and applies it', () => {
  withDir((dir) => {
    stub(dir, 'ssh', 'echo "ssh $*" >>"$STUB_DIR/calls"');

    const result = run(dir, 'app-setup.sh', ['OWNER/REPO']);
    assert.equal(result.status, 0, result.stderr);
    const log = calls(dir);
    assert.match(log, /ssh -t -L 8765:127\.0\.0\.1:8765 controller@builder01 ghalet app setup --scope OWNER\/REPO --scale-set builder01-macos --listen 127\.0\.0\.1:8765 --no-browser/);
    assert.match(log, /ssh controller@builder01 ghalet apply/);
    assert.match(log, /ssh controller@builder01 ghalet status --fail-on-error/);
  });
});

test('app-setup supports an organization runner group', () => {
  withDir((dir) => {
    stub(dir, 'ssh', 'echo "ssh $*" >>"$STUB_DIR/calls"');

    const result = run(dir, 'app-setup.sh', ['ORG', 'builder01-macos', 'builder01']);
    assert.equal(result.status, 0, result.stderr);
    assert.match(calls(dir), /ghalet app setup --scope ORG --scale-set builder01-macos --listen 127\.0\.0\.1:8765 --no-browser --runner-group builder01/);
  });
});

test('runner-tools installs rustup into the runner home and links proxies', () => {
  withDir((dir) => {
    stub(dir, 'sudo', `
      echo "sudo $*" >>"$STUB_DIR/calls"
      case "$*" in
        *" test -x /Users/runner/.cargo/bin/rustup") exit 1 ;;
        *"sh -c for tool"*) printf '%s\n' /Users/runner/.cargo/bin/cargo /Users/runner/.cargo/bin/rustc /Users/runner/.cargo/bin/rustup ;;
        *) exit 0 ;;
      esac`);
    stub(dir, 'curl', 'echo "curl $*" >>"$STUB_DIR/calls"\nwhile [ $# -gt 0 ]; do if [ "$1" = -o ]; then echo fake >"$2"; fi; shift; done');
    stub(dir, 'shasum', 'echo "shasum $*" >>"$STUB_DIR/calls"');

    const result = run(dir, 'runner-tools.sh', []);
    assert.equal(result.status, 0, result.stderr);
    const log = calls(dir);
    assert.match(log, /curl .* -o \/tmp\/builder01-rustup\.[^ ]+\/rustup-init .*rustup\/archive\/1\.29\.4\/aarch64-apple-darwin\/rustup-init/);
    assert.match(log, /shasum -a 256 -c -/);
    assert.match(log, /sudo -u runner env HOME=\/Users\/runner CARGO_HOME=\/Users\/runner\/\.cargo RUSTUP_HOME=\/Users\/runner\/\.rustup .*rustup-init -y --no-modify-path --profile default --default-toolchain stable/);
    assert.match(log, /sudo ln -sfn \/Users\/runner\/\.cargo\/bin\/cargo \/usr\/local\/bin\/cargo/);
    assert.match(log, /sudo ln -sfn \/Users\/runner\/\.cargo\/bin\/rustc \/usr\/local\/bin\/rustc/);
    assert.match(log, /sudo ln -sfn \/Users\/runner\/\.cargo\/bin\/rustup \/usr\/local\/bin\/rustup/);
  });
});

test('runner-tools keeps an installed rustup and still links proxies', () => {
  withDir((dir) => {
    stub(dir, 'sudo', `
      echo "sudo $*" >>"$STUB_DIR/calls"
      case "$*" in
        *"rustup --version"*) echo 'rustup 1.29.4 (abc 2026-01-01)' ;;
        *"sh -c for tool"*) printf '%s\n' /Users/runner/.cargo/bin/cargo ;;
        *) exit 0 ;;
      esac`);
    stub(dir, 'curl', 'echo "curl $*" >>"$STUB_DIR/calls"');
    stub(dir, 'shasum', 'echo "shasum $*" >>"$STUB_DIR/calls"');

    const result = run(dir, 'runner-tools.sh', []);
    assert.equal(result.status, 0, result.stderr);
    const log = calls(dir);
    assert.doesNotMatch(log, /curl/);
    assert.doesNotMatch(log, /rustup-init/);
    assert.match(log, /sudo ln -sfn \/Users\/runner\/\.cargo\/bin\/cargo \/usr\/local\/bin\/cargo/);
    assert.match(result.stderr, /rustup 1\.29\.4 already installed/);
  });
});

test('tailscale joins with the builder tag', () => {
  withDir((dir) => {
    stub(dir, 'sudo', 'echo "sudo $*" >>"$STUB_DIR/calls"\nexec "$@"');
    stub(dir, 'tailscale', 'echo "tailscale $*" >>"$STUB_DIR/calls"');

    const result = run(dir, 'tailscale.sh', []);
    assert.equal(result.status, 0, result.stderr);
    assert.match(calls(dir), /tailscale up --ssh --operator=steward --advertise-tags=tag:builder/);
  });
});

test('verify passes when every check is denied and fails when one succeeds', () => {
  withDir((dir) => {
    stub(dir, 'sudo', 'echo "sudo $*" >>"$STUB_DIR/calls"\nexit 1');
    const denied = run(dir, 'verify.sh', []);
    assert.equal(denied.status, 0, denied.stderr);
    assert.match(denied.stdout, /runner cannot: ssh as deploy/);
    assert.match(denied.stdout, /runner cannot: use sudo/);

    stub(dir, 'sudo', 'case "$*" in *"sudo -n true"*) exit 0 ;; *) exit 1 ;; esac');
    const leaked = run(dir, 'verify.sh', []);
    assert.equal(leaked.status, 1);
    assert.match(leaked.stderr, /runner could: use sudo/);
  });
});
