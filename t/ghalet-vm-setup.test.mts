// Behavior of darwin/ghalet/setup.sh against a fake limactl. Guest file
// commands (test, grep, python3) run for real on a local stand-in for
// /etc/ghalet/config.yaml; Lima, ghalet and systemctl calls are recorded.
import { strict as assert } from 'node:assert';
import { spawnSync } from 'node:child_process';
import { chmodSync, existsSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { before, test } from 'node:test';

const repo = fileURLToPath(new URL('..', import.meta.url));
const script = join(repo, 'darwin/ghalet/setup.sh');
const guestConfig = '/etc/ghalet/config.yaml';

// The config ghalet's systemd App wizard writes for a new target.
const wizardConfig = `targets:
  - scope: https://github.com/org
    scaleSet: label
runner:
  user: ghalet-runner
logs:
  root: /var/log/ghalet/runners
`;

let python = '';
before(() => {
  // Ubuntu cloud images ship PyYAML for cloud-init; use the flake's nixpkgs here.
  const result = spawnSync('nix', ['build', '--no-link', '--print-out-paths', '--impure', '--expr',
    `(builtins.getFlake ${JSON.stringify(`git+file://${repo}`)}).inputs.nixpkgs.legacyPackages.\${builtins.currentSystem}.python3.withPackages (ps: [ ps.pyyaml ])`,
  ], { encoding: 'utf8' });
  assert.equal(result.status, 0, result.stderr);
  python = `${result.stdout.trim()}/bin/python3`;
});

type Fake = { list?: string; config?: string; active?: boolean };

function run(fake: Fake, args: string[] = []) {
  const dir = mkdtempSync(join(tmpdir(), 'ghalet-vm-setup-'));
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
  test | grep) exec "\${args[@]}" ;;
  python3) exec ${JSON.stringify(python)} "\${args[@]:1}" ;;
  systemctl)
    [ "\${args[1]}" = is-active ] && exit ${fake.active ? 0 : 3}
    exit 0
    ;;
  ghalet)
    [ "\${args[1]} \${args[2]}" = "systemd app" ] && printf '%b' ${JSON.stringify(wizardConfig)} > ${JSON.stringify(config)}
    exit 0
    ;;
esac
`);
    chmodSync(limactl, 0o755);
    const result = spawnSync('bash', [script, ...args], {
      encoding: 'utf8',
      env: { ...process.env, GHALET_LIMACTL: limactl, GHALET_LIMA_TEMPLATE: '/tmpl.yaml', GHALET_JOB_STARTED_HOOK: join(repo, 'darwin/ghalet/job-started.sh'), GHALET_JOB_COMPLETED_HOOK: join(repo, 'darwin/ghalet/job-completed.sh') },
    });
    const calls = existsSync(log) ? readFileSync(log, 'utf8').trimEnd().split('\n') : [];
    const finalConfig = existsSync(config) ? readFileSync(config, 'utf8') : undefined;
    return { status: result.status, stderr: result.stderr, calls, config: finalConfig };
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
}

const shell = 'shell --workdir=/ ghalet ';
const target = ['--scope', 'org', '--scale-set', 'label'];
const wizard = `${shell}sudo ghalet systemd app setup --scope org --scale-set label --listen 127.0.0.1:8765`;
const setToolCache = `${shell}sudo python3 -c <script> ${guestConfig} RUNNER_TOOL_CACHE /var/lib/ghalet-runner/toolcache`;
const setJobHook = `${shell}sudo python3 -c <script> ${guestConfig} ACTIONS_RUNNER_HOOK_JOB_STARTED /usr/local/libexec/ghalet/job-started.sh`;
const setJobCompletedHook = `${shell}sudo python3 -c <script> ${guestConfig} ACTIONS_RUNNER_HOOK_JOB_COMPLETED /usr/local/libexec/ghalet/job-completed.sh`;
const installTmpBase = `${shell}sudo install -d -o ghalet-runner -g ghalet-runner -m 0700 /var/lib/ghalet-runner/tmp`;
const installJobHook = `${shell}sudo install -D -o root -g root -m 0755 /dev/stdin /usr/local/libexec/ghalet/job-started.sh`;
const installJobCompletedHook = `${shell}sudo install -D -o root -g root -m 0755 /dev/stdin /usr/local/libexec/ghalet/job-completed.sh`;
const hookChecks = [
  `${shell}sudo -u ghalet-runner test -r /usr/local/libexec/ghalet/job-started.sh`,
  `${shell}sudo -u ghalet-runner test -x /usr/local/libexec/ghalet/job-started.sh`,
  `${shell}sudo -u ghalet-runner test -r /usr/local/libexec/ghalet/job-completed.sh`,
  `${shell}sudo -u ghalet-runner test -x /usr/local/libexec/ghalet/job-completed.sh`,
];
const runnerCheck = `${shell}sudo grep -Eq ^[[:space:]]+user:[[:space:]]*ghalet-runner[[:space:]]*$ ${guestConfig}`;
const start = [
  `${shell}sudo ghalet config validate --config ${guestConfig}`,
  `${shell}sudo systemctl enable --now ghalet`,
  `${shell}sudo ghalet status --fail-on-error --config ${guestConfig}`,
];
// PyYAML writes sequences without indentation; ghalet reads either style.
const toolCacheConfig = `targets:
- scope: https://github.com/org
  scaleSet: label
runner:
  user: ghalet-runner
  env:
    RUNNER_TOOL_CACHE: /var/lib/ghalet-runner/toolcache
    ACTIONS_RUNNER_HOOK_JOB_STARTED: /usr/local/libexec/ghalet/job-started.sh
    ACTIONS_RUNNER_HOOK_JOB_COMPLETED: /usr/local/libexec/ghalet/job-completed.sh
logs:
  root: /var/log/ghalet/runners
`;

test('first run creates the VM, runs the wizard, sets the tool cache, and starts the service', () => {
  const { status, stderr, calls, config } = run({ list: 'other Running\n' }, target);
  assert.equal(status, 0, stderr);
  assert.deepEqual(calls, [
    'validate /tmpl.yaml',
    'list --format {{.Name}} {{.Status}}',
    'start --tty=false --name=ghalet /tmpl.yaml',
    `${shell}sudo test -e ${guestConfig}`,
    wizard,
    runnerCheck,
    setToolCache,
    setJobHook,
    setJobCompletedHook,
    installTmpBase,
    installJobHook,
    installJobCompletedHook,
    ...hookChecks,
    `${shell}sudo ghalet config validate --config ${guestConfig}`,
    `${shell}systemctl is-active --quiet ghalet`,
    ...start.slice(1),
  ]);
  assert.equal(config, toolCacheConfig);
});

test('rerun on a running VM resumes the wizard until config exists', () => {
  const { status, stderr, calls } = run({ list: 'ghalet Running\n' }, target);
  assert.equal(status, 0, stderr);
  assert.ok(!calls.some((c) => c.startsWith('start ')), calls.join('\n'));
  assert.ok(calls.includes(wizard));
});

test('rerun after setup adds the tool cache and reloads the running service', () => {
  // No target options: the existing configuration decides the targets.
  const { status, stderr, calls, config } = run({ list: 'ghalet Stopped\n', config: wizardConfig, active: true });
  assert.equal(status, 0, stderr);
  assert.deepEqual(calls, [
    'validate /tmpl.yaml',
    'list --format {{.Name}} {{.Status}}',
    'start --tty=false ghalet',
    `${shell}sudo test -e ${guestConfig}`,
    runnerCheck,
    setToolCache,
    setJobHook,
    setJobCompletedHook,
    installTmpBase,
    installJobHook,
    installJobCompletedHook,
    ...hookChecks,
    `${shell}sudo ghalet config validate --config ${guestConfig}`,
    `${shell}systemctl is-active --quiet ghalet`,
    `${shell}sudo systemctl reload ghalet`,
    ...start.slice(1),
  ]);
  assert.equal(config, toolCacheConfig);
});

test('keeps an existing tool cache setting and does not reload', () => {
  const custom = wizardConfig.replace('  user: ghalet-runner\n',
    '  user: ghalet-runner\n  env:\n    LANG: C.UTF-8\n    RUNNER_TOOL_CACHE: /srv/tools\n    ACTIONS_RUNNER_HOOK_JOB_STARTED: /usr/local/libexec/ghalet/job-started.sh\n    ACTIONS_RUNNER_HOOK_JOB_COMPLETED: /usr/local/libexec/ghalet/job-completed.sh\n');
  const { status, stderr, calls, config } = run({ list: 'ghalet Running\n', config: custom, active: true });
  assert.equal(status, 0, stderr);
  assert.equal(config, custom);
  assert.ok(!calls.some((c) => c.includes('reload') || c.includes('is-active')), calls.join('\n'));
});

test('adds the tool cache next to other runner env variables', () => {
  const withEnv = wizardConfig.replace('  user: ghalet-runner\n',
    '  user: ghalet-runner\n  env:\n    LANG: C.UTF-8\n');
  const { status, stderr, config } = run({ list: 'ghalet Running\n', config: withEnv }, []);
  assert.equal(status, 0, stderr);
  assert.match(config ?? '', /\n {2}env:\n {4}LANG: C\.UTF-8\n {4}RUNNER_TOOL_CACHE: \/var\/lib\/ghalet-runner\/toolcache\n/);
});

test('the wizard needs a scope and scale set', () => {
  const { status, stderr, calls } = run({ list: 'ghalet Running\n' }, ['--scope', 'org']);
  assert.equal(status, 2);
  assert.match(stderr, /--scope and --scale-set/);
  assert.ok(!calls.some((c) => c.includes('app setup')), calls.join('\n'));
});

test('options select the instance, runner group, and autostart', () => {
  const { status, stderr, calls } = run({ list: 'next Running\n' },
    ['--name', 'next', ...target, '--runner-group', 'group', '--autostart']);
  assert.equal(status, 0, stderr);
  assert.ok(calls.includes('shell --workdir=/ next sudo ghalet systemd app setup --scope org --scale-set label --listen 127.0.0.1:8765 --runner-group group'));
  assert.equal(calls.at(-1), 'autostart enable next');
});

test('refuses to start the service without the dedicated runner user', () => {
  const { status, stderr, calls } = run({ list: 'ghalet Running\n', config: 'targets: []\nrunner: {}\n' });
  assert.equal(status, 1);
  assert.match(stderr, /runner\.user/);
  assert.ok(!calls.some((c) => c.includes('systemctl') || c.includes('python3')), calls.join('\n'));
});

test('rejects unknown arguments before touching Lima', () => {
  const { status, calls } = run({}, ['--bogus']);
  assert.equal(status, 2);
  assert.deepEqual(calls, []);
});


test('refuses to replace another job-started hook', () => {
  const custom = wizardConfig.replace('  user: ghalet-runner\n',
    '  user: ghalet-runner\n  env:\n    RUNNER_TOOL_CACHE: /srv/tools\n    ACTIONS_RUNNER_HOOK_JOB_STARTED: /srv/custom-start.sh\n');
  const { status, stderr, calls, config } = run({ list: 'ghalet Running\n', config: custom, active: true });
  assert.notEqual(status, 0);
  assert.match(stderr, /existing job-started hook/);
  assert.equal(config, custom);
  assert.ok(!calls.includes(installJobHook));
  assert.ok(!calls.some(c => c.includes('systemctl')));
});

test('refuses to replace another job-completed hook', () => {
  const custom = wizardConfig.replace('  user: ghalet-runner\n',
    '  user: ghalet-runner\n  env:\n    RUNNER_TOOL_CACHE: /srv/tools\n    ACTIONS_RUNNER_HOOK_JOB_STARTED: /usr/local/libexec/ghalet/job-started.sh\n    ACTIONS_RUNNER_HOOK_JOB_COMPLETED: /srv/custom-complete.sh\n');
  const { status, stderr, calls, config } = run({ list: 'ghalet Running\n', config: custom, active: true });
  assert.notEqual(status, 0);
  assert.match(stderr, /existing job-completed hook/);
  assert.equal(config, custom);
  assert.ok(!calls.includes(installJobCompletedHook));
  assert.ok(!calls.some(c => c.includes('systemctl') || c.includes('install -d')));
});
