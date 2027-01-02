import { test } from 'node:test';
import { strict as assert } from 'node:assert';
import { mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import {
  isEligible,
  parseDuration,
  replaceHashAfterName,
  replaceVersion,
  updatePackage,
} from '../scripts/update-packages.mts';

function withRoot(fn: (root: string) => Promise<void>) {
  const root = mkdtempSync(join(tmpdir(), 'update-packages-'));
  mkdirSync(join(root, 'packages'), { recursive: true });
  return fn(root).finally(() => rmSync(root, { recursive: true, force: true }));
}

test('parseDuration reads cooldown units', () => {
  assert.equal(parseDuration('48h'), 48 * 3600 * 1000);
  assert.equal(parseDuration('1w2d'), (7 + 2) * 86400 * 1000);
  assert.equal(parseDuration('0s'), 0);
  assert.throws(() => parseDuration('48 hours'));
});

test('isEligible compares publish time with cooldown', () => {
  const now = new Date('2027-01-03T00:00:00Z');
  assert.equal(isEligible('2027-01-01T00:00:00Z', parseDuration('48h'), now), true);
  assert.equal(isEligible('2027-01-01T01:00:00Z', parseDuration('48h'), now), false);
});

test('replaceVersion and replaceHashAfterName reject invalid values', () => {
  const text = '{ version = "1.0.0"; hash = "sha256-old="; }';
  assert.throws(() => replaceVersion(text, '1.0.0"; system("x")'), /Invalid version/);
  assert.throws(() => replaceHashAfterName(text, 'missing', 'sha256-new='), /No source named/);
  assert.throws(() => replaceHashAfterName(text, 'asset', 'sha256-bad"'), /Invalid hash/);
});

test('replaceVersion and replaceHashAfterName update the intended entries', () => {
  const text = [
    '{',
    '  version = "1.0.0";',
    '  sources = {',
    '    a = { name = "asset-a"; hash = "sha256-old-a="; };',
    '    b = { name = "asset-b"; hash = "sha256-old-b="; };',
    '  };',
    '}',
  ].join('\n');
  const versioned = replaceVersion(text, '1.2.0');
  assert.match(versioned, /version = "1\.2\.0";/);
  const first = replaceHashAfterName(versioned, 'asset-b', 'sha256-new-b=');
  assert.match(first, /name = "asset-a"; hash = "sha256-old-a="/);
  assert.match(first, /name = "asset-b"; hash = "sha256-new-b="/);
});

test('updatePackage updates npm packages after the cooldown', () =>
  withRoot(async (root) => {
    const path = join(root, 'packages/demo.nix');
    writeFileSync(path, '{ version = "1.0.0"; hash = "sha256-old="; }\n');
    const packument = {
      'dist-tags': { latest: '1.2.0' },
      time: { '1.2.0': '2027-01-01T00:00:00Z' },
      versions: { '1.2.0': { dist: { tarball: 'https://example.test/demo.tgz' } } },
    };
    const pkg = { file: 'packages/demo.nix', source: 'npm' as const, package: 'demo' };

    const early = await updatePackage(root, pkg, '48h', {
      now: new Date('2027-01-01T12:00:00Z'),
      fetchJson: async () => packument,
      prefetch: async () => 'sha256-new=',
    });
    assert.equal(early.changed, false);
    assert.match(readFileSync(path, 'utf8'), /version = "1\.0\.0"/);

    const updated = await updatePackage(root, pkg, '48h', {
      now: new Date('2027-01-03T00:00:00Z'),
      fetchJson: async () => packument,
      prefetch: async () => 'sha256-new=',
    });
    assert.equal(updated.changed, true);
    const text = readFileSync(path, 'utf8');
    assert.match(text, /version = "1\.2\.0"/);
    assert.match(text, /hash = "sha256-new="/);

    const same = await updatePackage(root, pkg, '48h', {
      now: new Date('2027-01-04T00:00:00Z'),
      fetchJson: async () => packument,
      prefetch: async () => 'sha256-other=',
    });
    assert.equal(same.changed, false);
  }));

test('updatePackage updates GitHub release assets by name', () =>
  withRoot(async (root) => {
    const path = join(root, 'packages/tool.nix');
    writeFileSync(
      path,
      [
        '{',
        '  version = "0.1.0";',
        '  sources = {',
        '    a = { name = "tool-linux"; hash = "sha256-old-linux="; };',
        '    b = { name = "tool-darwin"; hash = "sha256-old-darwin="; };',
        '  };',
        '}',
        '',
      ].join('\n'),
    );
    const release = {
      tag_name: 'v0.2.0',
      published_at: '2027-01-01T00:00:00Z',
      assets: [
        { name: 'tool-linux', browser_download_url: 'https://example.test/linux' },
        { name: 'tool-darwin', browser_download_url: 'https://example.test/darwin' },
      ],
    };
    const updated = await updatePackage(
      root,
      { file: 'packages/tool.nix', source: 'github-release', repo: 'owner/tool', tagPrefix: 'v' },
      '48h',
      {
        now: new Date('2027-01-03T00:00:00Z'),
        fetchJson: async () => release,
        prefetch: async (url) => (url.endsWith('linux') ? 'sha256-new-linux=' : 'sha256-new-darwin='),
      },
    );
    assert.equal(updated.changed, true);
    const text = readFileSync(path, 'utf8');
    assert.match(text, /version = "0\.2\.0"/);
    assert.match(text, /name = "tool-linux"; hash = "sha256-new-linux="/);
    assert.match(text, /name = "tool-darwin"; hash = "sha256-new-darwin="/);
  }));
