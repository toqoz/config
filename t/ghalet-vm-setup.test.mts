// Behavior of darwin/ghalet/setup.sh against a fake limactl that records
// every call: which VM and guest steps run, and which are skipped.
import { strict as assert } from 'node:assert';
import { spawnSync } from 'node:child_process';
import { chmodSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { test } from 'node:test';

const script = fileURLToPath(new URL('../darwin/ghalet/setup.sh', import.meta.url));

type Fake = { list?: string; configExists?: boolean; runnerUser?: boolean };

function run(fake: Fake, args: string[] = []) {
  const dir = mkdtempSync(join(tmpdir(), 'ghalet-vm-setup-'));
  try {
    const log = join(dir, 'calls');
    const limactl = join(dir, 'limactl');
    writeFileSync(limactl, `#!/bin/bash
printf '%s\\n' "$*" >> ${JSON.stringify(log)}
case "$1 $*" in
  "list "*) printf '%b' ${JSON.stringify(fake.list ?? '')} ;;
  *"sudo test -e /etc/ghalet/config.yaml") exit ${fake.configExists ? 0 : 1} ;;
  *"sudo grep "*) exit ${fake.runnerUser === false ? 1 : 0} ;;
esac
`);
    chmodSync(limactl, 0o755);
    const result = spawnSync('bash', [script, ...args], {
      encoding: 'utf8',
      env: { ...process.env, GHALET_LIMACTL: limactl, GHALET_LIMA_TEMPLATE: '/tmpl.yaml' },
    });
    let calls: string[] = [];
    try { calls = readFileSync(log, 'utf8').trimEnd().split('\n'); } catch { /* no calls */ }
    return { status: result.status, stderr: result.stderr, calls };
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
}

const shell = 'shell --workdir=/ ghalet ';
const serviceSteps = [
  `${shell}sudo grep -Eq ^[[:space:]]+user:[[:space:]]*ghalet-runner[[:space:]]*$ /etc/ghalet/config.yaml`,
  `${shell}sudo ghalet config validate --config /etc/ghalet/config.yaml`,
  `${shell}sudo systemctl enable --now ghalet`,
  `${shell}sudo ghalet status --fail-on-error --config /etc/ghalet/config.yaml`,
];

const target = ['--scope', 'org', '--scale-set', 'label'];

test('first run creates the VM, runs the App wizard, and starts the service', () => {
  const { status, stderr, calls } = run({ list: 'other Running\n' }, target);
  assert.equal(status, 0, stderr);
  assert.deepEqual(calls, [
    'validate /tmpl.yaml',
    'list --format {{.Name}} {{.Status}}',
    'start --tty=false --name=ghalet /tmpl.yaml',
    `${shell}sudo test -e /etc/ghalet/config.yaml`,
    `${shell}sudo ghalet systemd app setup --scope org --scale-set label --listen 127.0.0.1:8765`,
    ...serviceSteps,
  ]);
});

test('rerun on a running VM resumes the wizard until config exists', () => {
  const { status, stderr, calls } = run({ list: 'ghalet Running\n' }, target);
  assert.equal(status, 0, stderr);
  assert.ok(!calls.some((c) => c.startsWith('start ')), calls.join('\n'));
  assert.ok(calls.includes(`${shell}sudo ghalet systemd app setup --scope org --scale-set label --listen 127.0.0.1:8765`));
});

test('the wizard needs a scope and scale set', () => {
  const { status, stderr, calls } = run({ list: 'ghalet Running\n' }, ['--scope', 'org']);
  assert.equal(status, 2);
  assert.match(stderr, /--scope and --scale-set/);
  assert.ok(!calls.some((c) => c.includes('app setup')), calls.join('\n'));
});

test('rerun starts a stopped VM and skips the wizard once config exists', () => {
  // No target options: the existing configuration decides the targets.
  const { status, stderr, calls } = run({ list: 'ghalet Stopped\n', configExists: true });
  assert.equal(status, 0, stderr);
  assert.deepEqual(calls, [
    'validate /tmpl.yaml',
    'list --format {{.Name}} {{.Status}}',
    'start --tty=false ghalet',
    `${shell}sudo test -e /etc/ghalet/config.yaml`,
    ...serviceSteps,
  ]);
});

test('options select the instance, runner group, and autostart', () => {
  const { status, stderr, calls } = run({ list: 'next Running\n' },
    ['--name', 'next', ...target, '--runner-group', 'group', '--autostart']);
  assert.equal(status, 0, stderr);
  assert.ok(calls.includes('shell --workdir=/ next sudo ghalet systemd app setup --scope org --scale-set label --listen 127.0.0.1:8765 --runner-group group'));
  assert.equal(calls.at(-1), 'autostart enable next');
});

test('refuses to start the service without the dedicated runner user', () => {
  const { status, stderr, calls } = run({ list: 'ghalet Running\n', configExists: true, runnerUser: false });
  assert.equal(status, 1);
  assert.match(stderr, /runner\.user/);
  assert.ok(!calls.some((c) => c.includes('systemctl')), calls.join('\n'));
});

test('rejects unknown arguments before touching Lima', () => {
  const { status, calls } = run({}, ['--bogus']);
  assert.equal(status, 2);
  assert.deepEqual(calls, []);
});
