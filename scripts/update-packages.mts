// Update locally packaged releases after their cooldown.
//
// The configuration lives in scripts/update-packages.json. The weekly launchd
// job on remilis runs this script in a temporary worktree, then opens a pull
// request when any file changed. Version and hash updates are computed here so
// the job needs no extra tools beyond nix.

import { execFileSync } from 'node:child_process';
import { readFileSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';

export type PackageConfig = {
  file: string;
  source: 'npm' | 'github-release';
  package?: string;
  repo?: string;
  tagPrefix?: string;
  cooldown?: string;
};

export type GroupConfig = {
  cooldown?: string;
  packages: Record<string, PackageConfig>;
};

export type Config = {
  groups: Record<string, GroupConfig>;
};

export type FetchJson = (url: string, headers?: Record<string, string>) => Promise<any>;
export type Prefetch = (url: string) => Promise<string>;

const VERSION = /\bversion = "([^"]+)";/;
const HASH = /hash = "sha256-[^"]+";/;
const NAME = /\bname = "([^"]+)";/g;

export function parseDuration(value: string): number {
  const match = /^(?:[0-9]+[wdhms])+$/.exec(value);
  if (!match) {
    throw new Error(`Invalid cooldown ${JSON.stringify(value)}. Use e.g. "48h", "1w2d", or "0s".`);
  }
  const units: Record<string, number> = { w: 604800, d: 86400, h: 3600, m: 60, s: 1 };
  let seconds = 0;
  for (const [, number, unit] of value.matchAll(/([0-9]+)([wdhms])/g)) {
    seconds += Number(number) * units[unit];
  }
  return seconds * 1000;
}

export function isEligible(publishedAt: string, cooldownMs: number, now: Date): boolean {
  const published = Date.parse(publishedAt);
  if (Number.isNaN(published)) {
    throw new Error(`Invalid publish time ${JSON.stringify(publishedAt)}`);
  }
  return published + cooldownMs <= now.getTime();
}

function compareVersions(a: string, b: string): number {
  const parts = (version: string) => version.split(/[.+-]/).map((part) => (/^[0-9]+$/.test(part) ? Number(part) : part));
  const left = parts(a);
  const right = parts(b);
  for (let index = 0; index < Math.max(left.length, right.length); index += 1) {
    const x = left[index];
    const y = right[index];
    if (x === y) continue;
    if (x === undefined) return -1;
    if (y === undefined) return 1;
    if (typeof x === 'number' && typeof y === 'number') return x - y;
    return String(x).localeCompare(String(y));
  }
  return 0;
}

function checkVersion(version: string): void {
  if (!/^[0-9A-Za-z.+_-]+$/.test(version)) {
    throw new Error(`Invalid version ${JSON.stringify(version)}`);
  }
}

function checkHash(hash: string): void {
  if (!/^sha256-[A-Za-z0-9+/=_-]+$/.test(hash)) {
    throw new Error(`Invalid hash ${JSON.stringify(hash)}`);
  }
}

export function replaceVersion(text: string, version: string): string {
  checkVersion(version);
  const match = VERSION.exec(text);
  if (!match) throw new Error('No version assignment found');
  const start = match.index + match[0].indexOf('"') + 1;
  const end = start + match[1].length;
  return text.slice(0, start) + version + text.slice(end);
}

export function replaceHashAfterName(text: string, name: string, hash: string): string {
  checkHash(hash);
  const names = [...text.matchAll(NAME)];
  const entry = names.find((match) => match[1] === name);
  if (!entry) throw new Error(`No source named ${name}`);
  const tail = text.slice(entry.index);
  const hashMatch = HASH.exec(tail);
  if (!hashMatch) throw new Error(`No hash after source ${name}`);
  const start = entry.index + hashMatch.index;
  return text.slice(0, start) + `hash = "${hash}";` + text.slice(start + hashMatch[0].length);
}

export function replaceAllHashes(text: string, hash: string): string {
  checkHash(hash);
  if (!HASH.test(text)) throw new Error('No hash found');
  return text.replace(new RegExp(HASH.source, 'g'), `hash = "${hash}";`);
}

function currentVersion(text: string): string {
  const match = VERSION.exec(text);
  if (!match) throw new Error('No version assignment found');
  return match[1];
}

export async function updateNpm(
  text: string,
  packument: any,
  prefetch: Prefetch,
  now: Date,
  cooldownMs: number,
): Promise<string> {
  const version = packument['dist-tags']?.latest;
  if (!version) throw new Error('npm packument has no dist-tags.latest');
  if (compareVersions(version, currentVersion(text)) <= 0) return text;
  const published = packument.time?.[version];
  if (!published) throw new Error(`npm packument has no publish time for ${version}`);
  if (!isEligible(published, cooldownMs, now)) return text;
  const tarball = packument.versions?.[version]?.dist?.tarball;
  if (!tarball) throw new Error(`npm packument has no tarball for ${version}`);
  const hash = await prefetch(tarball);
  return replaceAllHashes(replaceVersion(text, version), hash);
}

export async function updateGithub(
  text: string,
  release: any,
  prefetch: Prefetch,
  now: Date,
  cooldownMs: number,
  tagPrefix = '',
): Promise<string> {
  const tag = release.tag_name;
  if (!tag) throw new Error('GitHub release has no tag_name');
  const version = tag.startsWith(tagPrefix) ? tag.slice(tagPrefix.length) : tag;
  if (compareVersions(version, currentVersion(text)) <= 0) return text;
  if (!isEligible(release.published_at, cooldownMs, now)) return text;

  const assets = new Map<string, string>();
  for (const asset of release.assets ?? []) {
    assets.set(asset.name, asset.browser_download_url);
  }
  let updated = text;
  for (const [, name] of text.matchAll(NAME)) {
    const url = assets.get(name);
    if (!url) throw new Error(`Release ${tag} has no asset named ${name}`);
    updated = replaceHashAfterName(updated, name, await prefetch(url));
  }
  return replaceVersion(updated, version);
}

export type UpdateOptions = {
  now?: Date;
  fetchJson?: FetchJson;
  prefetch?: Prefetch;
};

export async function updatePackage(
  root: string,
  pkg: PackageConfig,
  groupCooldown: string,
  options: UpdateOptions = {},
): Promise<{ changed: boolean; reason: string }> {
  const now = options.now ?? new Date();
  const fetchJson = options.fetchJson ?? defaultFetchJson;
  const prefetch = options.prefetch ?? defaultPrefetch;
  const cooldown = parseDuration(pkg.cooldown ?? groupCooldown);
  const path = join(root, pkg.file);
  const text = readFileSync(path, 'utf8');
  let updated = text;

  if (pkg.source === 'npm') {
    if (!pkg.package) throw new Error('npm package entry needs a package name');
    const encoded = pkg.package.replace('/', '%2F');
    const packument = await fetchJson(`https://registry.npmjs.org/${encoded}`);
    updated = await updateNpm(text, packument, prefetch, now, cooldown);
  } else if (pkg.source === 'github-release') {
    if (!pkg.repo) throw new Error('github-release entry needs a repo');
    const release = await fetchJson(`https://api.github.com/repos/${pkg.repo}/releases/latest`, {
      Accept: 'application/vnd.github+json',
    });
    updated = await updateGithub(text, release, prefetch, now, cooldown, pkg.tagPrefix ?? '');
  } else {
    throw new Error(`Unsupported source ${String(pkg.source)}`);
  }

  if (updated === text) return { changed: false, reason: 'no eligible update' };
  writeFileSync(path, updated);
  return { changed: true, reason: 'updated' };
}

async function defaultFetchJson(url: string, headers: Record<string, string> = {}): Promise<any> {
  const isGithubApi = new URL(url).hostname === 'api.github.com';
  const response = await fetch(url, {
    headers: {
      'User-Agent': 'toqoz-config-updater',
      ...(isGithubApi && process.env.GH_TOKEN ? { Authorization: `Bearer ${process.env.GH_TOKEN}` } : {}),
      ...headers,
    },
  });
  if (!response.ok) throw new Error(`${url}: ${response.status} ${response.statusText}`);
  return response.json();
}

async function defaultPrefetch(url: string): Promise<string> {
  const output = execFileSync('nix', ['store', 'prefetch-file', '--json', '--hash-type', 'sha256', url], {
    encoding: 'utf8',
  });
  const hash = JSON.parse(output).hash;
  if (!hash) throw new Error(`prefetch-file returned no hash for ${url}`);
  return hash;
}

export async function main(argv: string[] = process.argv.slice(2)): Promise<void> {
  const groupIndex = argv.indexOf('--group');
  const onlyGroup = groupIndex === -1 ? undefined : argv[groupIndex + 1];
  const root = process.cwd();
  const config: Config = JSON.parse(readFileSync(join(root, 'scripts/update-packages.json'), 'utf8'));
  for (const [groupName, group] of Object.entries(config.groups)) {
    if (onlyGroup && onlyGroup !== groupName) continue;
    for (const [name, pkg] of Object.entries(group.packages)) {
      const result = await updatePackage(root, pkg, group.cooldown ?? '48h');
      console.log(`${name}: ${result.reason}`);
    }
  }
}

if (process.argv[1] && fileURLToPath(import.meta.url) === process.argv[1]) {
  main().catch((error) => {
    console.error(error instanceof Error ? error.message : error);
    process.exitCode = 1;
  });
}
