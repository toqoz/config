// Behavior of darwin/ghalet/resize.sh against a fake limactl. Guest file
// commands (test, python3) run for real on a local stand-in for
// /etc/ghalet/config.yaml; Lima, ghalet and systemctl calls are recorded.
// The fake `limactl list` prints `fake.list`: name, status, CPUs, memory bytes,
// disk bytes.
import { strict as assert } from 'node:assert';
import { spawnSync } from 'node:child_process';
import { chmodSync, existsSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { before, test } from 'node:test';

const repo = fileURLToPath(new URL('..', import.meta.url));
const script = join(repo, 'darwin/ghalet/resize.sh');
const guestConfig = '/etc/ghalet/config.yaml';

let python = '';
before(() => {
  // Ubuntu cloud images ship PyYAML for cloud-init; use the flake's nixpkgs here.
  const result = spawnSync('nix', ['build', '--no-link', '--print-out-paths', '--impure', '--expr',
    `(builtins.getFlake ${JSON.stringify(`git+file://${repo}`)}).inputs.nixpkgs.legacyPackages.\${builtins.currentSystem}.python3.withPackages (ps: [ ps.pyyaml ])`,
  ], { encoding: 'utf8' });
  assert.equal(result.status, 0, result.stderr);
  python = `${result.stdout.trim()}/bin/python3`;
});

type Fake = { list?: string; config?: string; active?: boolean; enabled?: boolean; result?: string };

function run(fake: Fake, args: string[] = []) {
  const dir = mkdtempSync(join(tmpdir(), 'ghalet-vm-resize-'));
  try {
    const log = join(dir, 'calls');
    const config = join(dir, 'config.yaml');
    if (fake.config !== undefined) writeFileSync(config, fake.config);
    const limactl = join(dir, 'limactl');
    writeFileSync(limactl, `#!/bin/bash
set -u
if [ "$1" = shell ] && [ "\${5:-}" = python3 ]; then
  printf '%s\\n' "\${*:1:6} <script> \${*:8}" >> ${JSON.stringify(log)}
else
  printf '%s\\n' "$*" >> ${JSON.stringify(log)}
fi
case "$1" in
  list) printf '%b' ${JSON.stringify(fake.list ?? '')}; exit 0 ;;
  shell) ;;
  *) exit 0 ;;
esac
shift 3
args=()
for arg in "$@"; do
  [ "$arg" = ${JSON.stringify(guestConfig)} ] && arg=${JSON.stringify(config)}
  args+=("$arg")
done
[ "\${args[0]}" = sudo ] && args=("\${args[@]:1}")
case "\${args[0]}" in
  test) exec "\${args[@]}" ;;
  python3) exec ${JSON.stringify(python)} "\${args[@]:1}" ;;
  systemctl)
    case "\${args[1]}" in
      is-active) exit ${fake.active ?? true ? 0 : 3} ;;
      is-enabled) exit ${fake.enabled ?? true ? 0 : 1} ;;
      show) echo ${JSON.stringify(fake.result ?? 'success')} ;;
    esac
    exit 0
    ;;
esac
exit 0
`);
    chmodSync(limactl, 0o755);
    const result = spawnSync('bash', [script, ...args], {
      encoding: 'utf8',
      env: { ...process.env, GHALET_LIMACTL: limactl },
    });
    const calls = existsSync(log) ? readFileSync(log, 'utf8').trimEnd().split('\n') : [];
    const finalConfig = existsSync(config) ? readFileSync(config, 'utf8') : undefined;
    return { status: result.status, stdout: result.stdout, stderr: result.stderr, calls, config: finalConfig };
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
}

const shell = 'shell --workdir=/ ghalet ';
const list = 'list --format {{.Name}} {{.Status}} {{.CPUs}} {{.Memory}} {{.Disk}}';
const hasConfig = `${shell}sudo test -e ${guestConfig}`;
const setLimits = (n = 4) => [
  hasConfig,
  `${shell}sudo python3 -c <script> ${guestConfig} ${n}`,
  `${shell}sudo ghalet config validate --config ${guestConfig}`,
];
const isActive = `${shell}systemctl is-active --quiet ghalet`;
const reload = `${shell}sudo systemctl reload ghalet`;
const waitService = [`${shell}systemctl is-enabled --quiet ghalet`, `${shell}sudo systemctl start ghalet`];
const finish = [isActive, `${shell}sudo ghalet status --fail-on-error --config ${guestConfig}`];
const stopGhalet = [`${shell}sudo systemctl stop ghalet`, `${shell}systemctl show ghalet -p Result --value`];
const startResized = (...edit: string[]) => [
  `edit --tty=false --start=false ${edit.join(' ')} ghalet`,
  'start --tty=false ghalet',
  ...waitService,
];

// `limactl list` rows: 2 CPUs, 4GiB memory and 40GiB disk, the size before
// any resize.
const running = 'ghalet Running 2 4294967296 42949672960\n';
const stopped = 'ghalet Stopped 2 4294967296 42949672960\n';

const wizardConfig = `targets:
  - scope: https://github.com/org
    scaleSet: label
runner:
  user: ghalet-runner
logs:
  root: /var/log/ghalet/runners
`;
// PyYAML writes sequences without indentation; ghalet reads either style.
const limitedConfig = `targets:
- scope: https://github.com/org
  scaleSet: label
  scaling:
    maxRunners: 4
runner:
  user: ghalet-runner
logs:
  root: /var/log/ghalet/runners
capacity:
  maxRunners: 4
`;

test('without values, prints the current ones and changes nothing', () => {
  const { status, stdout, stderr, calls, config } = run({ list: running, config: limitedConfig.replace('capacity:\n  maxRunners: 4\n', '') });
  assert.equal(status, 0, stderr);
  assert.equal(stdout, 'VM ghalet: Running, 2 CPUs, 4GiB memory, 40GiB disk\nmax runners: 2 (ghalet default)\nmax runners for label: 4\n');
  assert.deepEqual(calls, [list, hasConfig, `${shell}sudo python3 -c <script> ${guestConfig} show`]);
  assert.equal(config, limitedConfig.replace('capacity:\n  maxRunners: 4\n', ''));
});

test('without values, does not start a stopped VM', () => {
  const { status, stdout, stderr, calls } = run({ list: stopped, config: wizardConfig });
  assert.equal(status, 0, stderr);
  assert.equal(stdout, 'VM ghalet: Stopped, 2 CPUs, 4GiB memory, 40GiB disk\n');
  assert.deepEqual(calls, [list]);
});

test('--max-runners sets the limits and reloads the running service', () => {
  const { status, stderr, calls, config } = run({ list: running, config: wizardConfig }, ['--max-runners', '4']);
  assert.equal(status, 0, stderr);
  assert.deepEqual(calls, [list, ...setLimits(), isActive, reload, ...finish]);
  assert.equal(config, limitedConfig);
});

test('--max-runners replaces other limits and keeps other scaling settings', () => {
  const custom = wizardConfig.replace('    scaleSet: label\n',
    '    scaleSet: label\n    scaling:\n      minRunners: 1\n      maxRunners: 2\n') + 'capacity:\n  maxRunners: 2\n';
  const { status, stderr, config } = run({ list: running, config: custom }, ['--max-runners', '6']);
  assert.equal(status, 0, stderr);
  assert.match(config ?? '', /\n {2}scaling:\n {4}minRunners: 1\n {4}maxRunners: 6\n/);
  assert.match(config ?? '', /\ncapacity:\n {2}maxRunners: 6\n$/);
});

test('matching limits are not rewritten or reloaded', () => {
  const { status, stderr, calls, config } = run({ list: running, config: limitedConfig }, ['--max-runners', '4']);
  assert.equal(status, 0, stderr);
  assert.equal(config, limitedConfig);
  assert.deepEqual(calls, [list, ...setLimits(), ...finish]);
});

test('resizing a running VM stops ghalet first and leaves the limits alone', () => {
  const { status, stderr, calls, config } = run({ list: running, config: wizardConfig }, ['--cpus', '6', '--memory', '8']);
  assert.equal(status, 0, stderr);
  assert.deepEqual(calls, [list, hasConfig, ...stopGhalet, 'stop ghalet', ...startResized('--cpus 6 --memory 8'), ...finish]);
  assert.equal(config, wizardConfig);
});

test('--disk grows the disk of a running VM after stopping ghalet', () => {
  const { status, stderr, calls } = run({ list: running, config: wizardConfig }, ['--disk', '80']);
  assert.equal(status, 0, stderr);
  assert.deepEqual(calls, [list, hasConfig, ...stopGhalet, 'stop ghalet', ...startResized('--disk 80'), ...finish]);
});

test('only values that differ from the VM are edited', () => {
  const { status, stderr, calls } = run({ list: running, config: wizardConfig },
    ['--cpus', '2', '--memory', '8', '--disk', '40']);
  assert.equal(status, 0, stderr);
  assert.ok(calls.includes('edit --tty=false --start=false --memory 8 ghalet'), calls.join('\n'));
});

test('a matching size leaves the running VM alone', () => {
  const { status, stderr, calls } = run({ list: running, config: wizardConfig },
    ['--cpus', '2', '--memory', '4', '--disk', '40']);
  assert.equal(status, 0, stderr);
  assert.deepEqual(calls, [list, hasConfig, ...finish]);
});

test('refuses to shrink the disk before touching the VM', () => {
  const { status, stderr, calls } = run({ list: running, config: wizardConfig }, ['--disk', '20']);
  assert.equal(status, 1);
  assert.match(stderr, /40GiB disk; it can only grow/);
  assert.deepEqual(calls, [list]);
});

test('a new size and limit on a running VM set the limit, then restart without reloading', () => {
  const { status, stderr, calls, config } = run({ list: running, config: wizardConfig }, ['--memory', '8', '--max-runners', '4']);
  assert.equal(status, 0, stderr);
  assert.deepEqual(calls, [list, ...setLimits(), ...stopGhalet, 'stop ghalet', ...startResized('--memory 8'), ...finish]);
  assert.equal(config, limitedConfig);
});

test('a stopped VM is resized as it starts, then the new limit is reloaded', () => {
  const { status, stderr, calls } = run({ list: stopped, config: wizardConfig }, ['--memory', '12', '--max-runners', '4']);
  assert.equal(status, 0, stderr);
  assert.deepEqual(calls, [list, ...startResized('--memory 12'), ...setLimits(), isActive, reload, ...finish]);
});

test('a new limit starts a stopped VM without resizing it', () => {
  const { status, stderr, calls } = run({ list: stopped, config: wizardConfig }, ['--max-runners', '4']);
  assert.equal(status, 0, stderr);
  assert.deepEqual(calls, [list, 'start --tty=false ghalet', ...waitService, ...setLimits(), isActive, reload, ...finish]);
});

test('does not stop the VM when ghalet did not stop cleanly', () => {
  const { status, stderr, calls } = run({ list: running, config: wizardConfig, result: 'timeout' }, ['--cpus', '6']);
  assert.equal(status, 1);
  assert.match(stderr, /Result=timeout/);
  assert.equal(calls.at(-1), stopGhalet[1]);
});

test('a disabled service is neither started nor reloaded', () => {
  const { status, stderr, calls } = run({ list: stopped, config: wizardConfig, active: false, enabled: false },
    ['--memory', '8', '--max-runners', '4']);
  assert.equal(status, 0, stderr);
  assert.ok(!calls.some((c) => / (start|reload) ghalet$/.test(c) || c.includes('ghalet status')), calls.join('\n'));
});

test('needs a VM set up by ghalet-vm-setup', () => {
  for (const fake of [{ list: 'other Running 2 4294967296 42949672960\n' }, { list: running }]) {
    const { status, stderr, calls } = run(fake, ['--max-runners', '4']);
    assert.equal(status, 1, fake.list);
    assert.match(stderr, /run ghalet-vm-setup first/);
    assert.ok(!calls.some((c) => c.includes('python3') || /^(stop|edit|start) /.test(c)), calls.join('\n'));
  }
});

test('values must be positive integers', () => {
  for (const args of [['--memory', '8GiB'], ['--cpus', '0'], ['--disk', '0'], ['--max-runners', '-1']]) {
    const { status, stderr, calls } = run({ list: running }, args);
    assert.equal(status, 2, args.join(' '));
    assert.match(stderr, /positive integer/);
    assert.deepEqual(calls, []);
  }
});

test('--name selects the instance', () => {
  const { status, stderr, calls } = run({ list: 'next Running 2 4294967296 42949672960\n', config: wizardConfig }, ['--name', 'next', '--max-runners', '4']);
  assert.equal(status, 0, stderr);
  assert.ok(calls.includes(`shell --workdir=/ next sudo test -e ${guestConfig}`), calls.join('\n'));
});

test('rejects unknown arguments before touching Lima', () => {
  const { status, calls } = run({}, ['--bogus']);
  assert.equal(status, 2);
  assert.deepEqual(calls, []);
});
