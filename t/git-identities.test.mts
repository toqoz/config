// Contracts of the account selection in home/git-identities:
// - git takes the author from the owner in the repository's remotes, whatever its
//   case or URL form, and from the directory only while there is no remote;
// - gh runs with the configuration of the account that owns the repository it is
//   asked about, without any help from the shell;
// - a repository mentioned in a comment body never picks the account;
// - installing keeps what `gh auth login` wrote and other people's files.

import { test } from 'node:test';
import assert from 'node:assert/strict';
import { chmodSync, existsSync, lstatSync, mkdirSync, mkdtempSync, readFileSync, realpathSync, rmSync, statSync, symlinkSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { execFileSync, spawnSync } from 'node:child_process';

const GIT: string = execFileSync('sh', ['-c', 'command -v git'], { encoding: 'utf8' }).trim();
const IDENTITIES = [
  { org: 'Acme', user: 'acme-user', author_name: `Ann "A" O'Example`, author_email: 'ann@acme.example' },
  { org: 'octo-org', user: 'octo', author_name: 'Oct', author_email: 'oct@octo.example' },
];

function sandbox() {
  const home = realpathSync(mkdtempSync(join(tmpdir(), 'git-identities-')));
  const contexts = join(home, '.config/nix-contexts');
  const base = join(home, 'src/github.com');
  const templates = { hosts: join(home, 'hosts-template'), config: join(home, 'config-template') };
  writeFileSync(templates.hosts, 'initial hosts');
  writeFileSync(templates.config, 'initial config');
  IDENTITIES.forEach((fields, id) => {
    for (const name of ['gh', 'git']) mkdirSync(join(contexts, String(id), name), { recursive: true });
    for (const [field, value] of Object.entries(fields)) writeFileSync(join(contexts, String(id), field), value);
  });
  const install = (id: number) =>
    spawnSync('bash', ['scripts/install-git-identity.sh', join(contexts, String(id)), base, templates.hosts, templates.config], { encoding: 'utf8' });

  // The includes Home Manager writes, in the same order.
  mkdirSync(join(home, '.config/git'), { recursive: true });
  writeFileSync(
    join(home, '.config/git/config'),
    '[user]\n\tuseConfigOnly = true\n' +
      ['by-directory', 'by-remote']
        .flatMap((file) => [0, 1, 2, 3].map((id) => `[include]\n\tpath = ~/.config/nix-contexts/${id}/git/${file}\n`))
        .join(''),
  );

  const realGh = join(home, 'real-gh');
  writeFileSync(realGh, '#!/usr/bin/env bash\nprintf "config=%s\\n" "${GH_CONFIG_DIR-}"\nprintf "arg=%s\\n" "$@"\n[ "${3-}" != get ] || cat\n');
  const gh = join(home, 'gh');
  writeFileSync(gh, '#!/usr/bin/env bash\n' + readFileSync('home/git-identities/gh.sh', 'utf8').replaceAll('@gh@', realGh).replaceAll('@git@', GIT));
  for (const path of [realGh, gh]) chmodSync(path, 0o755);

  const env = { PATH: process.env.PATH, HOME: home, GIT_CONFIG_NOSYSTEM: '1' };
  const git = (cwd: string, ...args: string[]) => spawnSync(GIT, args, { cwd, env, encoding: 'utf8' });
  let count = 0;
  return {
    home, contexts, base, install, git,
    gh: (args: string[], cwd = home, extra: Record<string, string> = {}, input = '') =>
      spawnSync(gh, args, { cwd, input, encoding: 'utf8', env: { ...env, ...extra } }),
    repo: (remotes: Record<string, string>, dir = join(home, `work/${(count += 1)}`)): string => {
      mkdirSync(dir, { recursive: true });
      git(dir, 'init', '-q');
      for (const [name, url] of Object.entries(remotes)) git(dir, 'remote', 'add', name, url);
      return dir;
    },
    email: (dir: string) => git(dir, 'config', 'user.email').stdout.trim(),
    [Symbol.dispose]: () => rmSync(home, { recursive: true, force: true }),
  };
}

function withSandbox(run: (box: ReturnType<typeof sandbox>) => void, installed = true) {
  const box = sandbox();
  try {
    if (installed) IDENTITIES.forEach((_, id) => assert.equal(box.install(id).status, 0));
    run(box);
  } finally {
    box[Symbol.dispose]();
  }
}

test('git takes the author from the owner in the remotes', () =>
  withSandbox((box) => {
    const cases: [Record<string, string>, string][] = [
      [{ origin: 'https://github.com/acme/app' }, 'ann@acme.example'],
      [{ origin: 'https://github.com/ACME/app.git' }, 'ann@acme.example'],
      [{ origin: 'https://someone@github.com/Acme/app' }, 'ann@acme.example'],
      [{ origin: 'git@github.com:Octo-Org/x.git' }, 'oct@octo.example'],
      [{ origin: 'ssh://git@github.com/octo-org/x' }, 'oct@octo.example'],
      [{ origin: 'https://github.com/cli/cli', mine: 'https://github.com/acme/cli' }, 'ann@acme.example'],
      // Owners that only look alike, and other hosts.
      [{ origin: 'https://github.com/acme-tools/app' }, ''],
      [{ origin: 'https://github.com/other/acme' }, ''],
      [{ origin: 'https://example.com/acme/app' }, ''],
    ];
    for (const [remotes, expected] of cases) assert.equal(box.email(box.repo(remotes)), expected, JSON.stringify(remotes));

    const repo = box.repo({ origin: 'https://github.com/acme/app' });
    assert.equal(box.git(repo, 'commit', '-q', '--allow-empty', '-m', 'x').status, 0);
    assert.equal(box.git(repo, 'log', '-1', '--format=%an <%ae> %cn <%ce>').stdout.trim(), `Ann "A" O'Example <ann@acme.example> Ann "A" O'Example <ann@acme.example>`);
    const worktree = join(box.home, 'elsewhere');
    box.git(repo, 'worktree', 'add', '-q', worktree);
    assert.equal(box.email(worktree), 'ann@acme.example');

    const unknown = box.git(box.repo({ origin: 'https://github.com/other/x' }), 'commit', '-q', '--allow-empty', '-m', 'x');
    assert.notEqual(unknown.status, 0);
  }));

test('the directory counts until there is a remote, and the repository has the last word', () =>
  withSandbox((box) => {
    const repo = box.repo({}, join(box.base, 'acme/new'));
    assert.equal(box.email(repo), 'ann@acme.example');
    box.git(repo, 'remote', 'add', 'origin', 'https://github.com/octo-org/new');
    assert.equal(box.email(repo), 'oct@octo.example');
    box.git(repo, 'config', 'user.email', 'local@example.com');
    assert.equal(box.email(repo), 'local@example.com');
  }));

test('gh runs as the account of the repository it is asked about', () =>
  withSandbox((box) => {
    const acme = box.repo({ origin: 'https://github.com/acme/app.git' });
    const fork = box.repo({ upstream: 'https://github.com/cli/cli', origin: 'git@github.com:Octo-Org/cli.git' });
    const fresh = box.repo({}, join(box.base, 'octo-org/new'));
    const cases: [string[], string, number][] = [
      [['pr', 'list'], acme, 0],
      [['auth', 'status'], acme, 0],
      [['pr', 'view'], fork, 1],
      [['repo', 'create'], fresh, 1],
      [['pr', 'list', '-R', 'octo-org/x'], acme, 1],
      [['pr', 'list', '--repo=github.com/octo-org/x'], acme, 1],
      [['pr', 'create', '-f', '-R', 'octo-org/x'], acme, 1],
      [['pr', 'merge', '-m', 'https://github.com/octo-org/x/pull/1'], acme, 1],
      [['repo', 'clone', 'octo-org/x'], acme, 1],
      [['repo', 'list', 'octo-org'], acme, 1],
      [['api', '-X', 'POST', 'repos/octo-org/x/issues'], acme, 1],
      [['api', 'orgs/octo-org/repos?per_page=1'], acme, 1],
      [['api', 'graphql', '-f', 'owner=octo-org', '-f', 'query=x'], acme, 1],
      // {owner} is filled in by gh from the directory.
      [['api', 'repos/{owner}/{repo}/pulls'], acme, 0],
      // An owner without an identity, such as a fork's upstream.
      [['pr', 'view', '-R', 'cli/cli'], fork, 1],
      // Text is not a repository.
      [['pr', 'comment', '3', '-b', 'https://github.com/octo-org/x'], acme, 0],
      [['issue', 'create', '--title', 'octo-org/x', '--body', 'https://github.com/octo-org/x'], acme, 0],
      // A user that is not also an organization.
      [['repo', 'view', 'ACME-user/x'], fork, 0],
    ];
    for (const [args, cwd, id] of cases) {
      const result = box.gh(args, cwd);
      assert.equal(result.stdout, [`config=${box.contexts}/${id}/gh`, ...args.map((arg) => `arg=${arg}`), ''].join('\n'), args.join(' '));
      assert.equal(result.stderr, '', args.join(' '));
    }
    assert.match(box.gh(['api', 'user'], acme, { GITHUB_IDENTITY: 'octo' }).stdout, /nix-contexts\/1\/gh/);
    assert.notEqual(box.gh(['api', 'user'], acme, { GITHUB_IDENTITY: 'nobody' }).status, 0);
  }));

test('gh is left alone when the caller chose, or nothing matches', () =>
  withSandbox((box) => {
    const acme = box.repo({ origin: 'https://github.com/acme/app' });
    assert.match(box.gh(['pr', 'list'], acme, { GH_TOKEN: 'mine' }).stdout, /^config=\n/);
    assert.match(box.gh(['pr', 'list'], acme, { GH_CONFIG_DIR: '/mine' }).stdout, /^config=\/mine\n/);
    assert.match(box.gh(['--version'], acme).stdout, /^config=\n/);
    const unknown = box.gh(['api', 'user']);
    assert.match(unknown.stdout, /^config=\n/);
    assert.match(unknown.stderr, /no account for this command/);
    // A host without identities.
    rmSync(box.contexts, { recursive: true });
    assert.equal(box.gh(['api', 'user']).stderr, '');
  }));

test('git asks for the credentials of the repository it talks to', () =>
  withSandbox((box) => {
    const acme = box.repo({ origin: 'https://github.com/acme/app' });
    const ask = (path: string) => box.gh(['auth', 'git-credential', 'get'], acme, {}, `protocol=https\nhost=github.com\npath=${path}\n\n`).stdout;
    assert.match(ask('octo-org/x.git'), /^config=.*\/1\/gh\n(.*\n)*protocol=https\nhost=github.com\npath=octo-org\/x.git\n/);
    assert.match(ask('Acme/app'), /^config=.*\/0\/gh\n/);
    assert.match(ask('cli/cli.git'), /^config=\n/);
    // A repository shared by an owner that is not one of ours.
    assert.match(box.gh(['auth', 'git-credential', 'get'], acme, { GITHUB_IDENTITY: 'octo' }, 'protocol=https\nhost=github.com\npath=cli/cli\n\n').stdout, /^config=.*\/1\/gh\n/);
    assert.equal(box.gh(['auth', 'git-credential', 'store'], acme, {}, 'password=x\n').stdout, '');
  }));

test('installs over the direnv-based setup and keeps what is not its own', () =>
  withSandbox((box) => {
    const context = join(box.contexts, '0');
    const org = join(box.base, 'Acme');
    mkdirSync(org, { recursive: true });
    symlinkSync(join(context, 'gh'), join(org, '.gh'));
    symlinkSync(join(context, 'envrc'), join(org, '.envrc'));
    symlinkSync(join(box.home, 'old'), join(context, 'gh/hosts.yml'));
    assert.equal(box.install(0).status, 0);
    for (const path of [join(org, '.gh'), join(org, '.envrc')]) {
      assert.equal(lstatSync(path, { throwIfNoEntry: false }), undefined, path);
    }
    const hosts = join(context, 'gh/hosts.yml');
    assert.equal(readFileSync(hosts, 'utf8'), 'initial hosts');
    assert.equal(statSync(hosts).mode & 0o777, 0o600);

    writeFileSync(hosts, 'updated by gh');
    writeFileSync(join(org, '.envrc'), 'mine');
    assert.equal(box.install(0).status, 0);
    assert.equal(readFileSync(hosts, 'utf8'), 'updated by gh');
    assert.equal(readFileSync(join(org, '.envrc'), 'utf8'), 'mine');

    for (const [field, value] of [['org', '../escape'], ['org', ''], ['author_name', ''], ['author_email', 'a\nb']]) {
      const path = join(context, field);
      const before = readFileSync(path, 'utf8');
      writeFileSync(path, value);
      assert.notEqual(box.install(0).status, 0, `${field}=${value}`);
      writeFileSync(path, before);
    }
    assert.equal(existsSync(join(box.base, 'octo-org')), false);
  }, false));

test('T3 Code gets the account of each organization, next to its own settings', () => {
  const home = mkdtempSync(join(tmpdir(), 't3code-accounts-'));
  try {
    const settings = join(home, '.t3/userdata/settings.json');
    const jq = execFileSync('sh', ['-c', 'command -v jq'], { encoding: 'utf8' }).trim();
    const script = readFileSync('home/git-identities/t3code-accounts.sh', 'utf8').replace('@jq@', jq);
    const run = () => {
      const result = spawnSync('bash', ['-c', script], { encoding: 'utf8', env: { PATH: process.env.PATH, HOME: home } });
      assert.equal(result.status, 0, result.stderr);
      return result;
    };

    run();
    assert.equal(existsSync(settings), false, 'a machine without identities is left alone');

    [['Acme', 'acme-user'], ['octo', 'octo']].forEach(([org, user], id) => {
      const dir = join(home, '.config/nix-contexts', String(id));
      mkdirSync(dir, { recursive: true });
      writeFileSync(join(dir, 'org'), org);
      writeFileSync(join(dir, 'user'), `${user}\n`);
    });
    run();
    const owners = { acme: 'acme-user', octo: 'octo' };
    assert.deepEqual(JSON.parse(readFileSync(settings, 'utf8')).sourceControlHosts.github.hosts['github.com'], { owners });

    const own = { theme: 'dark', sourceControlHosts: { github: { hosts: { 'github.com': { account: 'octo', owners: { acme: 'old', other: 'x' } } } } } };
    writeFileSync(settings, JSON.stringify(own));
    run();
    assert.deepEqual(JSON.parse(readFileSync(settings, 'utf8')), {
      theme: 'dark',
      sourceControlHosts: { github: { hosts: { 'github.com': { account: 'octo', owners: { ...owners, other: 'x' } } } } },
    });

    const before = statSync(settings, { bigint: true });
    run();
    assert.equal(statSync(settings, { bigint: true }).ino, before.ino, 'an unchanged file is not replaced');

    writeFileSync(settings, 'not json');
    assert.match(run().stderr, /is not valid/);
    assert.equal(readFileSync(settings, 'utf8'), 'not json');
  } finally {
    rmSync(home, { recursive: true, force: true });
  }
});
