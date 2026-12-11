import { strict as assert } from 'node:assert';
import { spawnSync } from 'node:child_process';
import { existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, statSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { test } from 'node:test';

const hook = fileURLToPath(new URL('../darwin/ghalet/job-started.sh', import.meta.url));

test('job hook exports job-specific paths, preserves earlier env entries and creates private directories', () => {
  const dir = mkdtempSync(join(tmpdir(), 'ghalet-hook-'));
  try {
    for (const name of ['first job', 'second-job']) {
      const temp = join(dir, name);
      mkdirSync(temp);
      const envFile = join(temp, 'github-env');
      writeFileSync(envFile, 'EXISTING=value\n');
      const result = spawnSync('bash', [hook], { encoding: 'utf8', env: { PATH: process.env.PATH, RUNNER_TEMP: temp, GITHUB_ENV: envFile } });
      assert.equal(result.status, 0, result.stderr);
      assert.equal(readFileSync(envFile, 'utf8'), `EXISTING=value\nTMPDIR=${temp}/tmp\nNODE_COMPILE_CACHE=${temp}/node-compile-cache\n`);
      for (const child of ['tmp', 'node-compile-cache']) {
        assert.ok(statSync(join(temp, child)).isDirectory());
        assert.equal(statSync(join(temp, child)).mode & 0o777, 0o700);
      }
    }
  } finally { rmSync(dir, { recursive: true, force: true }); }
});

test('job hook rejects missing context and paths that cannot be exported safely', () => {
  const dir = mkdtempSync(join(tmpdir(), 'ghalet-hook-invalid-'));
  try {
    for (const temp of [undefined, 'relative', `${dir}\ninjected=value`]) {
      const envFile = join(dir, 'env');
      const result = spawnSync('bash', [hook], { encoding: 'utf8', env: { PATH: process.env.PATH, GITHUB_ENV: envFile, ...(temp === undefined ? {} : { RUNNER_TEMP: temp }) } });
      assert.notEqual(result.status, 0);
      assert.equal(existsSync(envFile), false);
    }
    const result = spawnSync('bash', [hook], { encoding: 'utf8', env: { PATH: process.env.PATH, RUNNER_TEMP: dir } });
    assert.notEqual(result.status, 0);
    assert.equal(existsSync(join(dir, 'tmp')), false);
  } finally { rmSync(dir, { recursive: true, force: true }); }
});
