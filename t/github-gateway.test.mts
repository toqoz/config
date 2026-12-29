// Contracts of the gh and git wrappers in home/github-gateway:
// - nothing changes until the machine has joined the gateway;
// - a command goes out as the account of the repository it names, and falls
//   back to the current directory's remotes;
// - a repository mentioned in a comment body never picks the account;
// - git gets the account of the repository it talks to, and a URL ending in .git.
//
// The real gh and wireproxy are replaced by stubs that print what they receive.

import { test } from 'node:test';
import assert from 'node:assert/strict';
import { chmodSync, existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { execFileSync, spawnSync } from 'node:child_process';

const GIT: string = execFileSync('sh', ['-c', 'command -v git'], { encoding: 'utf8' }).trim();

type Run = { status: number | null; stdout: string; stderr: string };

function sandbox(joined = true) {
  const home = mkdtempSync(join(tmpdir(), 'github-gateway-'));
  const state = join(home, '.local/state/github-gateway');
  const bin = join(home, 'bin');
  mkdirSync(state, { recursive: true });
  mkdirSync(bin);
  if (joined) writeFileSync(join(state, 'gitconfig'), '');

  const identities = [
    { org: 'Acme', user: 'acme-user' },
    { org: 'octo', user: 'octo' },
    // Another organization of the first account.
    { org: 'beta', user: 'Acme-User' },
  ];
  identities.forEach(({ org, user }, id) => {
    const dir = join(home, '.config/nix-contexts', String(id));
    mkdirSync(dir, { recursive: true });
    writeFileSync(join(dir, 'org'), org);
    writeFileSync(join(dir, 'user'), user);
  });

  const executable = (name: string, text: string): string => {
    const path = join(bin, name);
    writeFileSync(path, `#!/usr/bin/env bash\n${text}`);
    chmodSync(path, 0o755);
    return path;
  };
  const values: Record<string, string> = {
    gh: executable('real-gh', 'printf "token=%s proxy=%s\\n" "${GH_TOKEN-}" "${HTTPS_PROXY-}"\nprintf "arg=%s\\n" "$@"\n'),
    git: GIT,
    port: '3781',
    cacert: executable('cacert', ''),
    wireproxy: executable('real-wireproxy', 'printf "%s\\n" "$@"\n'),
  };
  const script = (name: string): string =>
    executable(
      name,
      readFileSync(`home/github-gateway/${name}.sh`, 'utf8').replace(/@(\w+)@/g, (_, key) => values[key]),
    );
  const scripts = { gh: script('gh'), git: script('git'), tunnel: script('tunnel') };

  const run = (name: keyof typeof scripts, args: string[], options: { cwd?: string; input?: string; env?: Record<string, string> } = {}): Run =>
    spawnSync(scripts[name], args, {
      encoding: 'utf8',
      cwd: options.cwd ?? home,
      input: options.input ?? '',
      env: { PATH: process.env.PATH, HOME: home, GIT_CONFIG_NOSYSTEM: '1', GIT_CEILING_DIRECTORIES: home, ...options.env },
    });
  const repo = (name: string, remotes: Record<string, string>): string => {
    const dir = join(home, name);
    execFileSync(GIT, ['init', '-q', dir]);
    for (const [remote, url] of Object.entries(remotes)) execFileSync(GIT, ['-C', dir, 'remote', 'add', remote, url]);
    return dir;
  };
  return { home, state, run, repo, [Symbol.dispose]: () => rmSync(home, { recursive: true, force: true }) };
}

const token = (result: Run): string => /^token=(\S*)/m.exec(result.stdout)?.[1] ?? '<not run>';

test('leaves gh and git alone until the machine has joined', () => {
  const box = sandbox(false);
  try {
    const dir = box.repo('work', { origin: 'https://github.com/acme/app' });
    const gh = box.run('gh', ['pr', 'list'], { cwd: dir });
    assert.equal(gh.stdout, 'token= proxy=\narg=pr\narg=list\n');
    assert.equal(gh.stderr, '');
    const url = box.run('git', ['remote', 'get-url', 'origin'], { cwd: dir });
    assert.equal(url.stdout, 'https://github.com/acme/app\n');
  } finally {
    box[Symbol.dispose]();
  }
});

test('picks the account from the command, then from the directory', () => {
  const box = sandbox();
  try {
    const acme = box.repo('acme', { origin: 'https://github.com/acme/app.git' });
    const fork = box.repo('fork', { upstream: 'https://github.com/cli/cli', origin: 'git@github.com:Octo/cli.git' });
    const cases: [string[], string, string][] = [
      [['pr', 'list'], acme, 'PH_github_0'],
      [['pr', 'merge', '3', '--merge'], acme, 'PH_github_0'],
      [['pr', 'view'], fork, 'PH_github_1'],
      [['pr', 'list', '-R', 'octo/x'], acme, 'PH_github_1'],
      [['pr', 'list', '--repo=github.com/octo/x'], acme, 'PH_github_1'],
      [['pr', 'create', '-f', '-R', 'octo/x'], acme, 'PH_github_1'],
      [['pr', 'merge', '-m', 'https://github.com/octo/x/pull/1'], acme, 'PH_github_1'],
      [['repo', 'clone', 'octo/x'], acme, 'PH_github_1'],
      [['repo', 'list', 'octo'], acme, 'PH_github_1'],
      [['api', '-X', 'POST', 'repos/octo/x/issues'], acme, 'PH_github_1'],
      [['api', 'orgs/octo/repos?per_page=1'], acme, 'PH_github_1'],
      [['pr', 'list', '-R', 'beta/x'], fork, 'PH_github_0'],
      [['api', 'graphql', '-f', 'owner=octo', '-f', 'query=x'], acme, 'PH_github_1'],
      // {owner} is filled in by gh from the directory.
      [['api', 'repos/{owner}/{repo}/pulls'], acme, 'PH_github_0'],
      // An owner without an identity, such as a fork's upstream.
      [['pr', 'view', '-R', 'cli/cli'], fork, 'PH_github_1'],
      // Text is not a repository.
      [['pr', 'comment', '3', '-b', 'https://github.com/octo/x'], acme, 'PH_github_0'],
      [['issue', 'create', '--title', 'octo/x', '--body', 'https://github.com/octo/x'], acme, 'PH_github_0'],
      // An account that shares no organization name.
      [['repo', 'view', 'ACME-user/x'], fork, 'PH_github_0'],
      [['auth', 'status'], acme, 'PH_github_0'],
    ];
    for (const [args, cwd, expected] of cases) {
      const result = box.run('gh', args, { cwd });
      assert.equal(token(result), expected, args.join(' '));
      assert.match(result.stdout, /proxy=http:\/\/127\.0\.0\.1:3781/, args.join(' '));
      assert.deepEqual(result.stdout.trim().split('\n').slice(1), args.map((arg) => `arg=${arg}`));
    }
    const named = box.run('gh', ['api', 'user'], { cwd: acme, env: { GITHUB_GATEWAY_IDENTITY: 'octo' } });
    assert.equal(token(named), 'PH_github_1');
    // A number names a context, not an account.
    assert.equal(token(box.run('gh', ['api', 'user'], { cwd: fork, env: { GITHUB_GATEWAY_IDENTITY: '2' } })), 'PH_github_0');
    assert.notEqual(box.run('gh', ['api', 'user'], { env: { GITHUB_GATEWAY_IDENTITY: 'nobody' } }).status, 0);
  } finally {
    box[Symbol.dispose]();
  }
});

test('sends no placeholder when the account is unknown or already chosen', () => {
  const box = sandbox();
  try {
    const acme = box.repo('acme', { origin: 'https://github.com/acme/app.git' });
    const unknown = box.run('gh', ['api', 'user']);
    assert.equal(token(unknown), '');
    assert.match(unknown.stderr, /no account for this command/);
    assert.equal(token(box.run('gh', ['auth', 'login'], { cwd: acme })), '');
    assert.equal(token(box.run('gh', ['--version'], { cwd: acme })), '');
    assert.equal(token(box.run('gh', ['pr', 'list'], { cwd: acme, env: { GH_TOKEN: 'mine' } })), 'mine');
    // Accounts are numbered by position, so a missing one must not shift the rest.
    rmSync(join(box.home, '.config/nix-contexts/0/user'));
    const shifted = box.run('gh', ['pr', 'list', '-R', 'octo/x'], { cwd: acme });
    assert.equal(token(shifted), '');
    assert.match(shifted.stderr, /is incomplete/);
  } finally {
    box[Symbol.dispose]();
  }
});

test('gives git the account of the repository it asks about', () => {
  const box = sandbox();
  try {
    const acme = box.repo('acme', { origin: 'https://github.com/acme/app.git' });
    const ask = (path: string) =>
      box.run('gh', ['auth', 'git-credential', 'get'], { cwd: acme, input: `protocol=https\nhost=github.com\npath=${path}\n\n` });
    assert.equal(ask('octo/x.git').stdout, 'username=x-access-token\npassword=PH_github_1\n');
    assert.equal(ask('Acme/app').stdout, 'username=x-access-token\npassword=PH_github_0\n');
    assert.match(ask('cli/cli.git').stdout, /arg=git-credential/);
    assert.equal(box.run('gh', ['auth', 'git-credential', 'store'], { input: 'password=x\n' }).stdout, '');
  } finally {
    box[Symbol.dispose]();
  }
});

test('adds .git to github.com URLs for commands that use the network', () => {
  const box = sandbox();
  try {
    const dir = box.repo('acme', {
      origin: 'https://github.com/acme/app',
      other: 'https://github.com/acme/app2.git',
      elsewhere: 'https://example.com/acme/app',
    });
    const urls = (args: string[], cwd = box.home) => box.run('git', args, { cwd }).stdout.trim();
    assert.equal(urls(['remote', 'get-url', 'origin'], dir), 'https://github.com/acme/app.git');
    assert.equal(urls(['-C', dir, 'remote', 'get-url', 'origin']), 'https://github.com/acme/app.git');
    assert.equal(urls(['remote', 'get-url', 'other'], dir), 'https://github.com/acme/app2.git');
    assert.equal(urls(['remote', 'get-url', 'elsewhere'], dir), 'https://example.com/acme/app');
    assert.equal(urls(['ls-remote', '--get-url', 'https://github.com/octo/x/']), 'https://github.com/octo/x.git/');
    assert.equal(urls(['ls-remote', '--get-url', 'https://github.com/octo/x.git']), 'https://github.com/octo/x.git');
    // The stored remote stays as it was.
    assert.equal(urls(['config', 'remote.origin.url'], dir), 'https://github.com/acme/app');
  } finally {
    box[Symbol.dispose]();
  }
});

test('derives the tunnel from the files clawpatrol join writes', () => {
  const box = sandbox(false);
  try {
    // Not joined: a marker left from an earlier join is removed.
    writeFileSync(join(box.state, 'gitconfig'), 'stale');
    assert.equal(box.run('tunnel', []).status, 0);
    assert.equal(existsSync(join(box.state, 'gitconfig')), false);

    mkdirSync(join(box.home, '.config/clawpatrol'), { recursive: true });
    mkdirSync(join(box.home, '.clawpatrol'));
    writeFileSync(join(box.home, '.config/clawpatrol/wg.conf'), '[Interface]\nPrivateKey = k\nDNS = 9.9.9.9\n\n[Peer]\nEndpoint = harbor01:51820\n');
    writeFileSync(join(box.home, '.clawpatrol/ca.crt'), 'gateway-ca\n');
    const result = box.run('tunnel', []);
    assert.equal(result.status, 0, result.stderr);
    const config = readFileSync(join(box.state, 'wireproxy.conf'), 'utf8');
    assert.match(config, /^\[Interface\]\nMTU = 1200\nDNS = 1\.1\.1\.1\nPrivateKey = k\n/);
    assert.doesNotMatch(config, /9\.9\.9\.9/);
    assert.match(config, /\[http\]\nBindAddress = 127\.0\.0\.1:3781\n$/);
    assert.match(readFileSync(join(box.state, 'ca-bundle.crt'), 'utf8'), /gateway-ca/);
    const get = (key: string, url: string) =>
      execFileSync(GIT, ['config', '--file', join(box.state, 'gitconfig'), '--get-urlmatch', key, url], { encoding: 'utf8' }).trim();
    assert.equal(get('http.proxy', 'https://github.com/acme/app.git'), 'http://127.0.0.1:3781');
    assert.equal(get('credential.useHttpPath', 'https://github.com/acme/app.git'), 'true');
  } finally {
    box[Symbol.dispose]();
  }
});
