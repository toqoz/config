// Contracts of dsh-token (home/deepseek-harness/token.sh):
// - the newest token is in 1Password before any token leaves the log;
// - the log keeps its inode, its length, and everything else in it, because DSH
//   has it open;
// - tokens stay out of command arguments and out of the output;
// - every call to 1Password uses the service account and names the vault.
//
// The real home/zsh/functions/op signs in, with a stub `security` as the
// Keychain. A stub `ssh` runs the remote commands here, and a stub `op` keeps
// its items in a JSON file. The real 1Password CLI is not involved.

import { test } from 'node:test';
import type { TestContext } from 'node:test';
import assert from 'node:assert/strict';
import { chmodSync, existsSync, mkdtempSync, readFileSync, rmSync, statSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { execFileSync, spawnSync } from 'node:child_process';

const TITLE = 'DSH forge01';
const VAULT = 'Shared with Agents of Forge';
const SERVICE_ACCOUNT = 'ops_service-account';
const ROOT = 'https://forge01.example.ts.net:3080/';
const OLD = 'old-Token_'.padEnd(43, 'a');
const NEW = 'new-Token_'.padEnd(43, 'b');
const LATER = 'later-Token_'.padEnd(43, 'c');
const line = (token: string): string => `dsh web: ${ROOT}?token=${token}\n`;
const LOG = `日本語の行\n${line(OLD)}something else: token=unrelated\n${line(NEW)}ready\n`;

type Field = { id: string; label: string; type?: string; purpose?: string; value?: string };
type Item = { id: string; title: string; vault?: string; category?: string; urls?: { href: string }[]; fields: Field[] };

const OP = `
const fs = require('node:fs');
const { ITEMS, CALLS, OP_MODE, LOG_FILE, LATER_LINE } = process.env;
const args = process.argv.slice(2);
fs.appendFileSync(CALLS, JSON.stringify(['op', ...args]) + '\\n');
const items = JSON.parse(fs.readFileSync(ITEMS, 'utf8'));
const save = () => fs.writeFileSync(ITEMS, JSON.stringify(items));
const print = (value) => console.log(JSON.stringify(value));
const [, verb, id] = args;
if (process.env.OP_SERVICE_ACCOUNT_TOKEN !== '${SERVICE_ACCOUNT}') { console.error('no service account'); process.exit(1); }
if (args[args.indexOf('--vault') + 1] !== '${VAULT}') { console.error('no vault'); process.exit(1); }
if (OP_MODE === 'signed-out') { console.error('not signed in'); process.exit(1); }
if (verb === 'list') print(items.map(({ id, title }) => ({ id, title })));
if (verb === 'get') {
  const item = structuredClone(items.find((item) => item.id === id));
  if (!args.includes('--reveal')) for (const field of item.fields) if (field.type === 'CONCEALED') field.value = '[hidden]';
  print(item);
}
if (verb === 'create' || verb === 'edit') {
  const input = JSON.parse(fs.readFileSync(0, 'utf8'));
  if (OP_MODE === 'rejects') { console.error('no write access'); process.exit(1); }
  if (OP_MODE === 'forgets') for (const field of input.fields) field.value = '';
  if (OP_MODE === 'restarts') fs.appendFileSync(LOG_FILE, LATER_LINE);
  if (verb === 'edit') Object.assign(items.find((item) => item.id === id), input);
  else items.push({ ...input, id: 'item1', urls: [{ href: args[args.indexOf('--url') + 1] }] });
  save();
  print(items.at(-1));
}
`;

function setup(t: TestContext, { log = LOG, items = [] as Item[], over = 'ssh' } = {}) {
  const dir = mkdtempSync(join(tmpdir(), 'dsh-token-'));
  t.after(() => rmSync(dir, { recursive: true, force: true }));
  const logFile = join(dir, 'stdout.log');
  const itemsFile = join(dir, 'items.json');
  const calls = join(dir, 'calls');
  // Over SSH the path exists only on the other side.
  const remoteLog = join(dir, 'on-forge01', 'stdout.log');
  writeFileSync(logFile, log);
  writeFileSync(itemsFile, JSON.stringify(items));
  const executable = (name: string, text: string): void => {
    writeFileSync(join(dir, name), text);
    chmodSync(join(dir, name), 0o755);
  };
  executable('op.cjs', OP);
  executable('op', `#!/usr/bin/env bash\nexec "${process.execPath}" "${join(dir, 'op.cjs')}" "$@"\n`);
  executable('ssh', `#!/usr/bin/env bash
    while [ "$1" = -o ]; do shift 2; done
    [ "$1" = agent@forge01 ] || exit 255
    printf 'ssh %s\\n' "$2" >>"$CALLS"
    if [ -n "\${SSH_READ_ONLY-}" ] && [[ $2 == */perl* ]]; then exit 0; fi
    exec bash -c "\${2//"$REMOTE_LOG"/$LOG_FILE}"`);
  executable('security', `#!/usr/bin/env bash
    [ "$*" = "find-generic-password -s 1password-cli -a service-account-token -w" ] && echo ${SERVICE_ACCOUNT}`);
  const values: Record<string, string> = {
    host: 'agent@forge01',
    log: over === 'ssh' ? remoteLog : logFile,
    vault: VAULT,
    title: TITLE,
    op: join(process.cwd(), 'home/zsh/functions/op'),
    jq: execFileSync('sh', ['-c', 'command -v jq'], { encoding: 'utf8' }).trim(),
  };
  // The options that writeShellApplication puts in front of the script.
  executable('dsh-token', '#!/usr/bin/env bash\nset -o errexit -o nounset -o pipefail\n'
    + readFileSync('home/deepseek-harness/token.sh', 'utf8').replace(/@(\w+)@/g, (_, key) => values[key]));
  return {
    logFile,
    log: () => readFileSync(logFile, 'utf8'),
    items: (): Item[] => JSON.parse(readFileSync(itemsFile, 'utf8')),
    calls: () => (existsSync(calls) ? readFileSync(calls, 'utf8') : ''),
    run: (env: NodeJS.ProcessEnv = {}, args: string[] = []) => spawnSync(join(dir, 'dsh-token'), args, {
      encoding: 'utf8',
      timeout: 20_000,
      env: {
        ...process.env, PATH: `${dir}:${process.env.PATH}`,
        OP_SERVICE_ACCOUNT_TOKEN: '', __NIX_DARWIN_SET_ENVIRONMENT_DONE: '1',
        CALLS: calls, ITEMS: itemsFile, LOG_FILE: logFile, REMOTE_LOG: remoteLog, LATER_LINE: line(LATER), ...env,
      },
    }),
  };
}

const value = (item: Item, label: string) => item.fields.find((field) => field.label === label)?.value;

for (const over of ['ssh', 'local']) test(`saves the newest token in a new item and blanks every token in place (${over})`, (t) => {
  const w = setup(t, { over });
  const before = statSync(w.logFile);
  const r = w.run();
  assert.equal(r.status, 0, r.stderr);

  const [item, ...rest] = w.items();
  assert.deepEqual(rest, []);
  assert.equal(item.title, TITLE);
  assert.equal(item.category, 'LOGIN');
  assert.deepEqual(item.urls, [{ href: ROOT }]);
  assert.equal(value(item, 'password'), NEW);
  assert.equal(value(item, 'sign-in URL'), `${ROOT}?token=${NEW}`);
  assert.ok(item.fields.every((field) => field.type === 'CONCEALED'));

  assert.equal(w.log(), LOG.replace(OLD, '*'.repeat(43)).replace(NEW, '*'.repeat(43)));
  const after = statSync(w.logFile);
  assert.deepEqual([after.ino, after.size], [before.ino, before.size]);

  assert.equal(w.calls().includes('ssh '), over === 'ssh');
  for (const token of [OLD, NEW, SERVICE_ACCOUNT]) {
    assert.ok(!w.calls().includes(token), 'a token is in the arguments of a command');
    assert.ok(!(r.stdout + r.stderr).includes(token), 'a token is in the output');
  }
});

test('updates the existing item and keeps its other fields', (t) => {
  const other: Item = { id: 'other', title: 'Something else', fields: [] };
  const existing: Item = {
    id: 'mine',
    title: TITLE,
    fields: [
      { id: 'password', label: 'password', type: 'CONCEALED', value: OLD },
      { id: 'x1', label: 'sign-in URL', type: 'CONCEALED', value: `${ROOT}?token=${OLD}` },
      { id: 'x2', label: 'recovery', type: 'CONCEALED', value: 'keep me' },
    ],
  };
  const w = setup(t, { items: [other, existing] });
  const r = w.run();
  assert.equal(r.status, 0, r.stderr);
  const items = w.items();
  assert.equal(items.length, 2);
  assert.equal(value(items[1], 'password'), NEW);
  assert.equal(value(items[1], 'sign-in URL'), `${ROOT}?token=${NEW}`);
  assert.equal(value(items[1], 'recovery'), 'keep me');
});

for (const mode of ['signed-out', 'rejects', 'forgets']) {
  test(`leaves the log alone when 1Password does not keep the token (${mode})`, (t) => {
    const w = setup(t);
    const r = w.run({ OP_MODE: mode });
    assert.notEqual(r.status, 0);
    assert.equal(w.log(), LOG);
  });
}

test('does not guess between two items of the same name', (t) => {
  const w = setup(t, { items: [{ id: 'a', title: TITLE, fields: [] }, { id: 'b', title: TITLE, fields: [] }] });
  const r = w.run();
  assert.notEqual(r.status, 0);
  assert.match(r.stderr, /more than one item/);
  assert.equal(w.log(), LOG);
});

test('keeps a token that DSH prints while the command runs', (t) => {
  const w = setup(t);
  const r = w.run({ OP_MODE: 'restarts' });
  assert.equal(r.status, 1);
  assert.match(r.stderr, /run dsh-token again/);
  assert.ok(!w.log().includes(NEW));
  assert.ok(w.log().endsWith(line(LATER)));

  assert.equal(w.run().status, 0);
  assert.equal(w.items().length, 1);
  assert.equal(value(w.items()[0], 'password'), LATER);
  assert.ok(!w.log().includes(LATER));
});

test('reports a blanking that ssh wrongly calls successful', (t) => {
  const w = setup(t);
  const r = w.run({ SSH_READ_ONLY: '1' });
  assert.equal(r.status, 1);
  assert.match(r.stderr, /could not blank/);
});

test('says so when the log has no token, without asking 1Password', (t) => {
  const w = setup(t);
  assert.equal(w.run().status, 0);
  const calls = w.calls().length;
  const r = w.run();
  assert.equal(r.status, 1);
  assert.match(r.stderr, /no token in/);
  assert.ok(!w.calls().slice(calls).includes('"op"'));
});

test('takes no arguments', (t) => {
  assert.equal(setup(t).run({}, ['extra']).status, 64);
});
