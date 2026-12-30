import { strict as assert } from 'node:assert';
import { spawnSync } from 'node:child_process';
import {
  existsSync,
  lstatSync,
  mkdirSync,
  mkdtempSync,
  readFileSync,
  readlinkSync,
  realpathSync,
  rmSync,
  statSync,
  symlinkSync,
  writeFileSync,
} from 'node:fs';
import { createServer } from 'node:net';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { test } from 'node:test';

const hook = fileURLToPath(new URL('../darwin/ghalet/job-started.sh', import.meta.url));
const completedHook = fileURLToPath(new URL('../darwin/ghalet/job-completed.sh', import.meta.url));

function runHook(script: string, temp: string | undefined, envFile: string | undefined, base: string) {
  return spawnSync('bash', [script], {
    encoding: 'utf8',
    env: {
      PATH: process.env.PATH,
      GHALET_TMP_BASE: base,
      ...(temp === undefined ? {} : { RUNNER_TEMP: temp }),
      ...(envFile === undefined ? {} : { GITHUB_ENV: envFile }),
    },
  });
}

function tmpdirFromEnv(envFile: string) {
  const line = readFileSync(envFile, 'utf8').split('\n').find((entry) => entry.startsWith('TMPDIR='));
  assert.ok(line, 'TMPDIR is missing from GITHUB_ENV');
  return line.slice('TMPDIR='.length);
}

test('job hook exports a short TMPDIR link and preserves earlier env entries', () => {
  const dir = mkdtempSync(join(tmpdir(), 'ghalet-hook-'));
  const base = mkdtempSync('/tmp/gh-');
  try {
    const links = new Set<string>();
    for (const name of ['first job', 'second-job']) {
      const temp = join(dir, name);
      mkdirSync(temp);
      const envFile = join(temp, 'github-env');
      writeFileSync(envFile, 'EXISTING=value\n');
      const result = runHook(hook, temp, envFile, base);
      assert.equal(result.status, 0, result.stderr);

      const tmp = tmpdirFromEnv(envFile);
      links.add(tmp);
      assert.ok(Buffer.byteLength(tmp) <= 40, `${tmp} is too long`);
      assert.equal(lstatSync(tmp).isSymbolicLink(), true);
      assert.equal(readlinkSync(tmp), join(temp, 'tmp'));
      assert.equal(realpathSync(tmp), realpathSync(join(temp, 'tmp')));
      assert.equal(readFileSync(envFile, 'utf8').split('\n')[0], 'EXISTING=value');
      assert.ok(readFileSync(envFile, 'utf8').includes(`NODE_COMPILE_CACHE=${temp}/node-compile-cache\n`));
      for (const child of ['tmp', 'node-compile-cache']) {
        assert.ok(statSync(join(temp, child)).isDirectory());
        assert.equal(statSync(join(temp, child)).mode & 0o777, 0o700);
      }
    }
    assert.equal(links.size, 2);
  } finally {
    rmSync(dir, { recursive: true, force: true });
    rmSync(base, { recursive: true, force: true });
  }
});

test('TMPDIR under a long ghalet RUNNER_TEMP accepts a UNIX domain socket and is cleaned on completion', async () => {
  const dir = mkdtempSync(join(tmpdir(), 'ghalet-hook-'));
  const base = mkdtempSync('/tmp/gh-');
  try {
    // The raw RUNNER_TEMP path must exceed the 108-byte sun_path limit to prove
    // that the hook's short TMPDIR link is what makes the socket work.
    // os.tmpdir() varies in length (/tmp when TMPDIR is unset, /var/folders/...
    // in macOS GUI sessions), so pad the path to avoid depending on it.
    const temp = join(dir, 'x'.repeat(108), 'runs', '12345678-1234-1234-1234-123456789abc', 'work', '_temp');
    mkdirSync(temp, { recursive: true });
    const longSocketPath = join(temp, 'tmp', 'tsx-999', '1234567.pipe');
    assert.ok(Buffer.byteLength(longSocketPath) > 108, 'the raw runner path must exceed the Linux socket limit');

    const envFile = join(dir, 'github-env');
    const result = runHook(hook, temp, envFile, base);
    assert.equal(result.status, 0, result.stderr);

    const tmp = tmpdirFromEnv(envFile);
    assert.ok(Buffer.byteLength(tmp) <= 40, `${tmp} is too long`);
    assert.equal(realpathSync(tmp), realpathSync(join(temp, 'tmp')));

    const socketDir = join(tmp, 'tsx-999');
    mkdirSync(socketDir);
    const socketPath = join(socketDir, '1234567.pipe');
    const server = createServer();
    await new Promise<void>((resolve, reject) => {
      server.once('error', reject);
      server.listen(socketPath, resolve);
    });
    try {
      assert.ok(Buffer.byteLength(socketPath) <= 108);
      assert.ok(existsSync(socketPath));
    } finally {
      await new Promise<void>((resolve) => server.close(() => resolve()));
    }

    const completed = runHook(completedHook, temp, undefined, base);
    assert.equal(completed.status, 0, completed.stderr);
    assert.throws(() => lstatSync(tmp), { code: 'ENOENT' });
    assert.ok(existsSync(join(temp, 'tmp')), 'the runner owns the target directory cleanup');
  } finally {
    rmSync(dir, { recursive: true, force: true });
    rmSync(base, { recursive: true, force: true });
  }
});

test('job hook removes dangling links left by earlier abnormal exits', () => {
  const dir = mkdtempSync(join(tmpdir(), 'ghalet-hook-'));
  const base = mkdtempSync('/tmp/gh-');
  try {
    const stale = join(base, 'stale-link');
    symlinkSync(join(dir, 'gone', 'tmp'), stale);
    const temp = join(dir, 'current');
    mkdirSync(temp);
    const envFile = join(dir, 'github-env');
    const result = runHook(hook, temp, envFile, base);
    assert.equal(result.status, 0, result.stderr);
    assert.throws(() => lstatSync(stale), { code: 'ENOENT' });
    assert.equal(lstatSync(tmpdirFromEnv(envFile)).isSymbolicLink(), true);
  } finally {
    rmSync(dir, { recursive: true, force: true });
    rmSync(base, { recursive: true, force: true });
  }
});

test('job hook rejects missing context and paths that cannot be exported safely', () => {
  const dir = mkdtempSync(join(tmpdir(), 'ghalet-hook-invalid-'));
  const base = mkdtempSync('/tmp/gh-');
  try {
    for (const temp of [undefined, 'relative', `${dir}\ninjected=value`]) {
      const envFile = join(dir, 'env');
      const result = runHook(hook, temp, envFile, base);
      assert.notEqual(result.status, 0);
      assert.equal(existsSync(envFile), false);
    }
    const result = runHook(hook, dir, undefined, base);
    assert.notEqual(result.status, 0);
    assert.equal(existsSync(join(dir, 'tmp')), false);

    const completed = runHook(completedHook, `${dir}\ninjected=value`, undefined, base);
    assert.notEqual(completed.status, 0);
  } finally {
    rmSync(dir, { recursive: true, force: true });
    rmSync(base, { recursive: true, force: true });
  }
});
