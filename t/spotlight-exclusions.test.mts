import { strict as assert } from 'node:assert';
import { spawnSync } from 'node:child_process';
import { mkdtempSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { test } from 'node:test';

const script = fileURLToPath(new URL('../scripts/spotlight-exclusions.sh', import.meta.url));

function run(plist: string, ...paths: string[]) {
  return spawnSync('bash', [script, plist, ...paths], { encoding: 'utf8' });
}

function exclusions(plist: string): string[] {
  const out = spawnSync('plutil', ['-extract', 'Exclusions', 'json', '-o', '-', plist], { encoding: 'utf8' });
  assert.equal(out.status, 0, out.stderr);
  return JSON.parse(out.stdout);
}

function withPlist(fn: (plist: string) => void) {
  const dir = mkdtempSync(join(tmpdir(), 'spotlight-exclusions-'));
  try {
    const plist = join(dir, 'VolumeConfiguration.plist');
    const created = spawnSync('plutil', ['-create', 'binary1', plist], { encoding: 'utf8' });
    assert.equal(created.status, 0, created.stderr);
    fn(plist);
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
}

test('creates Exclusions and appends paths, then reports no change', { skip: process.platform !== 'darwin' }, () => {
  withPlist((plist) => {
    const first = run(plist, '/Users/u/src', '/Users/u/with space');
    assert.equal(first.status, 0, first.stderr);
    assert.deepEqual(exclusions(plist), ['/Users/u/src', '/Users/u/with space']);

    const second = run(plist, '/Users/u/src', '/Users/u/with space');
    assert.equal(second.status, 3, second.stderr);
    assert.deepEqual(exclusions(plist), ['/Users/u/src', '/Users/u/with space']);
  });
});

test('keeps entries added outside nix and does not duplicate', { skip: process.platform !== 'darwin' }, () => {
  withPlist((plist) => {
    spawnSync('plutil', ['-insert', 'Exclusions', '-array', plist]);
    spawnSync('plutil', ['-insert', 'Exclusions', '-string', '/Users/u/manual', '-append', plist]);
    spawnSync('plutil', ['-insert', 'Exclusions', '-string', '/Users/u/src', '-append', plist]);

    const result = run(plist, '/Users/u/src', '/Users/u/new');
    assert.equal(result.status, 0, result.stderr);
    assert.deepEqual(exclusions(plist), ['/Users/u/manual', '/Users/u/src', '/Users/u/new']);
  });
});

test('fails without modifying anything when the plist is unreadable', { skip: process.platform !== 'darwin' }, () => {
  const result = run('/nonexistent/VolumeConfiguration.plist', '/Users/u/src');
  assert.notEqual(result.status, 0);
  assert.notEqual(result.status, 3);
});
