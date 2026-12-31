// The swap provision of darwin/ghalet/lima.yaml, run on local stand-ins for
// the guest's files. fallocate, mkswap and swapon are fakes that record calls.
import { strict as assert } from 'node:assert';
import { spawnSync } from 'node:child_process';
import { chmodSync, existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, statSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { test } from 'node:test';

const template = readFileSync(fileURLToPath(new URL('../darwin/ghalet/lima.yaml', import.meta.url)), 'utf8');
const scripts = [...template.matchAll(/^    script: \|\n((?:      .*\n|\n)+)/gm)]
  .map((match) => match[1].replace(/^ {6}/gm, ''));
// README applies the script to an existing VM as .provision[3].
const swapScript = scripts[3];

const noSwaps = 'Filename Type Size Used Priority\n';
const rootfs = 'LABEL=cloudimg-rootfs / ext4 discard 0 1\n';

function guest(t: { after(fn: () => void): void }) {
  const dir = mkdtempSync(join(tmpdir(), 'ghalet-swap-'));
  t.after(() => rmSync(dir, { recursive: true, force: true }));
  const path = { swapfile: join(dir, 'swapfile'), fstab: join(dir, 'fstab'), swaps: join(dir, 'swaps'), calls: join(dir, 'calls') };
  writeFileSync(path.fstab, rootfs);
  writeFileSync(path.swaps, noSwaps);
  writeFileSync(path.calls, '');
  const bin = join(dir, 'bin');
  mkdirSync(bin);
  const fake = (name: string, body: string) => {
    writeFileSync(join(bin, name), `#!/bin/sh\necho "${name} $*" >> '${path.calls}'\n${body}\n`);
    chmodSync(join(bin, name), 0o755);
  };
  fake('fallocate', ': > "$3"');
  fake('mkswap', '[ -z "${MKSWAP_FAILS:-}" ]');
  fake('swapon', `echo "$1 file 4194300 0 -2" >> '${path.swaps}'`);
  const script = swapScript
    .replaceAll('/etc/fstab', path.fstab)
    .replaceAll('/proc/swaps', path.swaps)
    .replaceAll('swapfile=/swapfile', `swapfile=${path.swapfile}`);
  return {
    path,
    run: (env = {}) => spawnSync('sh', ['-s'], { input: script, encoding: 'utf8', env: { ...process.env, PATH: `${bin}:${process.env.PATH}`, ...env } }),
    takeCalls: () => {
      const calls = readFileSync(path.calls, 'utf8').replaceAll(path.swapfile, '/swapfile').split('\n').filter(Boolean);
      writeFileSync(path.calls, '');
      return calls;
    },
  };
}

test('creates 4 GiB of swap once and enables it when it is off', (t) => {
  const { path, run, takeCalls } = guest(t);
  const first = run();
  assert.equal(first.status, 0, first.stderr);
  assert.deepEqual(takeCalls(), ['fallocate -l 4GiB /swapfile.new', 'mkswap /swapfile.new', 'swapon /swapfile']);
  assert.equal(statSync(path.swapfile).mode & 0o777, 0o600);
  const fstab = `${rootfs}${path.swapfile} none swap sw 0 0\n`;
  assert.equal(readFileSync(path.fstab, 'utf8'), fstab);

  const again = run();
  assert.equal(again.status, 0, again.stderr);
  assert.deepEqual(takeCalls(), []);
  assert.equal(readFileSync(path.fstab, 'utf8'), fstab);

  writeFileSync(path.swaps, noSwaps);
  const off = run();
  assert.equal(off.status, 0, off.stderr);
  assert.deepEqual(takeCalls(), ['swapon /swapfile']);
  assert.equal(readFileSync(path.fstab, 'utf8'), fstab);
});

test('a failed setup leaves no swap file behind and the next run completes', (t) => {
  const { path, run, takeCalls } = guest(t);
  assert.notEqual(run({ MKSWAP_FAILS: '1' }).status, 0);
  assert.equal(existsSync(path.swapfile), false);
  assert.equal(existsSync(`${path.swapfile}.new`), false);
  assert.equal(readFileSync(path.fstab, 'utf8'), rootfs);
  takeCalls();

  const retry = run();
  assert.equal(retry.status, 0, retry.stderr);
  assert.equal(takeCalls().at(-1), 'swapon /swapfile');
});
