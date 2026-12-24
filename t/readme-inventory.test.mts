// Keep the README's update-path tables in step with the configuration.
//
// Every installed thing whose version does not move with `flake.lock` needs
// a documented update path, and every documented row must still exist. Both
// directions drifted before (a package table missing three local builds, a
// Homebrew table missing five declarations, a removed package still listed),
// so assert the correspondence instead of relying on review.
//
// Run from the repo root:
//   node --test t/*.test.mts
//
// The checks are intentionally shallow: they compare declared names against
// README text, not the meaning of the prose. A failure means either the
// configuration gained a declaration that needs an update path, or the README
// names something the configuration no longer has. We do not auto-fix, because
// the update path (and its classification) is a reviewer decision.
//
// TypeScript runs natively via Node's built-in type-stripping.

import { test } from 'node:test';
import { strict as assert } from 'node:assert';
import { readdirSync, readFileSync, existsSync } from 'node:fs';
import { join, resolve, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';

const REPO: string = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const README: string = readFileSync(join(REPO, 'README.md'), 'utf8');

/** Markdown section body for a heading, ending at the next heading of any level. */
function section(text: string, heading: string): string {
  const start = text.indexOf(`\n${heading}\n`);
  assert.notEqual(start, -1, `README.md is missing the "${heading}" section`);
  const body = text.slice(start + heading.length + 2);
  const next = body.search(/\n#{2,3} /);
  return next === -1 ? body : body.slice(0, next);
}

/** `packages/*.nix` paths, as linked from the local package table. */
function localPackages(): string[] {
  return readdirSync(join(REPO, 'packages'))
    .filter((name) => name.endsWith('.nix'))
    .sort();
}

/** Drop comments so a commented-out declaration is not treated as real. */
function stripComments(source: string): string {
  return source
    .replace(/\/\*[\s\S]*?\*\//g, '')
    .split('\n')
    .filter((line) => !/^\s*#/.test(line))
    .join('\n');
}

/** Split a Nix list body on top-level commas. */
function listElements(body: string): string[] {
  const elements: string[] = [];
  let depth = 0;
  let current = '';
  for (const char of body) {
    if ('([{'.includes(char)) depth += 1;
    else if (')]}'.includes(char)) depth -= 1;
    if (char === ',' && depth === 0) {
      elements.push(current.trim());
      current = '';
      continue;
    }
    current += char;
  }
  if (current.trim()) elements.push(current.trim());
  return elements;
}

/**
 * Values assigned to `key` across a set of Nix files. Handles both the bare
 * list form (`casks = [ "a" ]`) and the attribute-set entry form Homebrew
 * allows in `brews` (`brews = [ { name = "a"; ... } ]`). `masApps` is an
 * attrset, so its keys are collected instead.
 */
function homebrewValues(files: string[], key: string): Set<string> {
  const values = new Set<string>();
  for (const file of files) {
    const source = stripComments(readFileSync(file, 'utf8'));
    for (const match of source.matchAll(new RegExp(`\\b${key}\\s*=\\s*([\\[{])`, 'g'))) {
      const open = match[1];
      const close = open === '[' ? ']' : '}';
      let depth = 0;
      let body = '';
      for (let i = match.index + match[0].length - 1; i < source.length; i += 1) {
        const char = source[i];
        if (char === open) depth += 1;
        if (char === close) depth -= 1;
        if (depth === 0) break;
        if (depth > 0) body += char;
      }
      body = body.slice(1);
      if (key === 'masApps') {
        for (const entry of body.matchAll(/([A-Za-z][A-Za-z0-9_]*)\s*=\s*\d+/g)) {
          values.add(entry[1]);
        }
        continue;
      }
      for (const element of listElements(body)) {
        const named = element.match(/^\{\s*name\s*=\s*"([^"]+)"/);
        if (named) {
          values.add(named[1]);
          continue;
        }
        const plain = element.match(/^"([^"]+)"$/);
        if (plain) values.add(plain[1]);
      }
    }
    // `homebrew.masApps.Xcode = 497799835;` (dotted form).
    for (const match of source.matchAll(/\bmasApps\.([A-Za-z][A-Za-z0-9_]*)\s*=/g)) {
      values.add(match[1]);
    }
  }
  return values;
}

function nixFiles(root: string): string[] {
  const found: string[] = [];
  const walk = (dir: string): void => {
    for (const entry of readdirSync(dir, { withFileTypes: true })) {
      const path = join(dir, entry.name);
      if (entry.isDirectory()) walk(path);
      else if (entry.name.endsWith('.nix')) found.push(path);
    }
  };
  walk(join(REPO, root));
  return found;
}

/** Backticked tokens in the Homebrew table rows, which name installed packages. */
function homebrewTableTokens(sectionBody: string): string[] {
  return sectionBody
    .split('\n')
    .filter((line) => line.startsWith('|'))
    .flatMap((line) => [...line.matchAll(/`([^`]+)`/g)].map((match) => match[1]));
}

/** Body of the top-level `inputs = { ... }` block. */
function flakeInputBody(source: string): string {
  const start = source.indexOf('inputs = {');
  assert.notEqual(start, -1, 'flake.nix has no top-level inputs block');
  const open = source.indexOf('{', start);
  let depth = 0;
  for (let i = open; i < source.length; i += 1) {
    if (source[i] === '{') depth += 1;
    else if (source[i] === '}' && --depth === 0) return source.slice(open + 1, i);
  }
  assert.fail('the inputs block in flake.nix is not closed');
}

/** Top-level `flake.nix` input names. */
function flakeInputs(): string[] {
  const body = flakeInputBody(stripComments(readFileSync(join(REPO, 'flake.nix'), 'utf8')));
  const names = new Set<string>();
  for (const line of body.split('\n')) {
    const match = line.match(/^ {4}([A-Za-z][A-Za-z0-9-]*)\s*(?:\.url)?\s*=/);
    if (match) names.add(match[1]);
  }
  assert.ok(names.size > 0, 'no flake inputs were found; the parser is out of date');
  return [...names].sort();
}

const localSection = section(README, '### Local Nix packages');
const homebrewSection = section(README, '### Homebrew');
const darwinNix = [...nixFiles('darwin'), ...nixFiles('hosts')];

test('every file in packages/ is listed in the local package table', () => {
  const missing = localPackages().filter((name) => !localSection.includes(`packages/${name}`));
  assert.deepEqual(
    missing,
    [],
    `README.md "Local Nix packages" does not link ${missing.map((name) => `packages/${name}`).join(', ')}. ` +
      'Each locally built package needs a row so its pin has a documented update path.',
  );
});

test('the local package table does not list definitions that no longer exist', () => {
  const linked = [...localSection.matchAll(/\(packages\/([^)]+)\)/g)].map((match) => match[1]);
  const stale = linked.filter((name) => !existsSync(join(REPO, 'packages', name)));
  assert.deepEqual(stale, [], `README.md links packages/ definitions that do not exist: ${stale.join(', ')}`);
});

test('every Homebrew declaration has an update-path row', () => {
  const declared = [
    ...homebrewValues(darwinNix, 'casks'),
    ...homebrewValues(darwinNix, 'brews'),
    ...homebrewValues(darwinNix, 'masApps'),
  ].sort();
  assert.ok(declared.length > 0, 'no Homebrew declarations were found; the parser is out of date');
  const missing = declared.filter((name) => !homebrewSection.includes(`\`${name}\``));
  assert.deepEqual(missing, [], `README.md "Homebrew" table does not list ${missing.join(', ')}`);
});

test('the Homebrew table does not list packages that are no longer declared', () => {
  const declared = new Set([
    ...homebrewValues(darwinNix, 'casks'),
    ...homebrewValues(darwinNix, 'brews'),
    ...homebrewValues(darwinNix, 'masApps'),
    ...homebrewValues(darwinNix, 'taps'),
  ]);
  // Column labels that name a source rather than a package.
  const labels = new Set(['masApps']);
  const stale = homebrewTableTokens(homebrewSection).filter(
    (token) => !declared.has(token) && !labels.has(token),
  );
  assert.deepEqual(stale, [], `README.md "Homebrew" table lists ${stale.join(', ')}, which is not declared anywhere`);
});

test('every flake input is documented in the update workflow', () => {
  const missing = flakeInputs().filter((name) => !README.includes(`\`${name}\``));
  assert.deepEqual(
    missing,
    [],
    `README.md does not document the flake input(s) ${missing.join(', ')}; ` +
      'an input without a documented update path cannot be kept current.',
  );
});
