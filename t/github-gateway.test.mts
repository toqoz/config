// Contracts of the gateway client in home/github-gateway, behind the account
// selection of home/git-identities:
// - nothing changes until the machine has joined the gateway;
// - gh and git then send the placeholder of the chosen account;
// - git asks for URLs that end in .git;
// - T3 Code gets every account's placeholder and a socket that leads to the gateway.
//
// The real gh and wireproxy are replaced by stubs that print what they receive.

import { test } from 'node:test';
import assert from 'node:assert/strict';
import { chmodSync, existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { execFileSync, spawn, spawnSync } from 'node:child_process';
import { once } from 'node:events';
import http from 'node:http';
import { TLSSocket } from 'node:tls';
import { setTimeout as sleep } from 'node:timers/promises';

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
  const script = (name: string, file: string, overrides: Record<string, string> = {}): string =>
    executable(name, readFileSync(file, 'utf8').replace(/@(\w+)@/g, (_, key) => ({ ...values, ...overrides })[key]));
  const gatewayGh = script('gateway-gh', 'home/github-gateway/gh.sh');
  const scripts = {
    gh: script('gh', 'home/git-identities/gh.sh', { gh: gatewayGh }),
    git: script('git', 'home/github-gateway/git.sh'),
    tunnel: script('tunnel', 'home/github-gateway/tunnel.sh'),
  };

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

test('swaps the chosen account for its placeholder', () => {
  const box = sandbox();
  try {
    const acme = box.repo('acme', { origin: 'https://github.com/acme/app.git' });
    const cases: [string[], string][] = [
      [['pr', 'list'], 'PH_github_0'],
      [['auth', 'status'], 'PH_github_0'],
      [['pr', 'merge', '3', '-R', 'octo/x'], 'PH_github_1'],
      // Another organization of the first account.
      [['pr', 'list', '-R', 'beta/x'], 'PH_github_0'],
    ];
    for (const [args, expected] of cases) {
      const result = box.run('gh', args, { cwd: acme });
      assert.equal(result.stdout, [`token=${expected} proxy=http://127.0.0.1:3781`, ...args.map((arg) => `arg=${arg}`), ''].join('\n'), args.join(' '));
    }

    // No account, an account the caller brought, and commands about the local token.
    assert.match(box.run('gh', ['api', 'user']).stdout, /^token= proxy=\n/);
    assert.match(box.run('gh', ['pr', 'list'], { cwd: acme, env: { GH_TOKEN: 'mine' } }).stdout, /^token=mine proxy=\n/);
    assert.match(box.run('gh', ['auth', 'login'], { cwd: acme }).stdout, /^token= proxy=\n/);

    // Accounts are numbered by position, so a missing one must not shift the rest.
    rmSync(join(box.home, '.config/nix-contexts/0/user'));
    const shifted = box.run('gh', ['pr', 'list', '-R', 'octo/x'], { cwd: acme });
    assert.notEqual(shifted.status, 0);
    assert.match(shifted.stderr, /is incomplete/);
  } finally {
    box[Symbol.dispose]();
  }
});

test('gives T3 Code every login and the socket, and its agents the usual choice', () => {
  const box = sandbox();
  try {
    const config = join(box.state, 'gh');
    for (const args of [['config', 'get', 'http_unix_socket'], ['auth', 'token', '--user', 'octo'], ['auth', 'status', '--json', 'hosts']]) {
      const result = box.run('gh', args);
      assert.equal(result.stdout, ['token= proxy=', ...args.map((arg) => `arg=${arg}`), ''].join('\n'));
      assert.equal(result.stderr, '');
    }
    assert.equal(readFileSync(join(config, 'hosts.yml'), 'utf8'), `github.com:
    users:
        acme-user:
            oauth_token: PH_github_0
        octo:
            oauth_token: PH_github_1
    user: acme-user
    oauth_token: PH_github_0
`);
    assert.equal(readFileSync(join(config, 'config.yml'), 'utf8'), `version: "1"\nhttp_unix_socket: ${join(box.state, 'api.sock')}\n`);

    // T3 Code sets GH_TOKEN for an agent; the repository of the command still decides.
    const acme = box.repo('acme', { origin: 'https://github.com/acme/app.git' });
    const agent = box.run('gh', ['pr', 'list', '-R', 'octo/x'], { cwd: acme, env: { GH_TOKEN: 'PH_github_0' } });
    assert.match(agent.stdout, /^token=PH_github_1 proxy=http/);

    const alone = sandbox(false);
    alone.run('gh', ['auth', 'token']);
    assert.equal(existsSync(join(alone.state, 'gh')), false);
    alone[Symbol.dispose]();
  } finally {
    box[Symbol.dispose]();
  }
});

test('the socket passes GitHub requests on through the proxy', async (t) => {
  const dir = mkdtempSync(join(tmpdir(), 'github-socket-'));
  const file = (name: string) => join(dir, name);
  execFileSync('openssl', ['req', '-x509', '-newkey', 'rsa:2048', '-nodes', '-days', '1', '-subj', '/CN=api.github.com',
    '-addext', 'subjectAltName=DNS:api.github.com', '-keyout', file('key.pem'), '-out', file('cert.pem')], { stdio: 'ignore' });

  // Stands in for the gateway: a proxy that answers for api.github.com itself.
  const github = http.createServer(async (request, response) => {
    let body = '';
    for await (const chunk of request) body += chunk;
    const { method, url, headers } = request;
    response.setHeader('x-from', 'github').writeHead(201);
    response.write(JSON.stringify({ method, url, host: headers.host, authorization: headers.authorization, body }));
    if (url !== '/events') response.end();
  });
  const connects: string[] = [];
  const proxy = http.createServer().on('connect', (request, socket) => {
    connects.push(request.url!);
    socket.write('HTTP/1.1 200 OK\r\n\r\n');
    const tls = new TLSSocket(socket, { isServer: true, key: readFileSync(file('key.pem')), cert: readFileSync(file('cert.pem')) });
    tls.on('error', () => {});
    github.emit('connection', tls);
  });
  await once(proxy.listen(0, '127.0.0.1'), 'listening');
  const { port } = proxy.address() as { port: number };

  writeFileSync(file('api.sock'), 'left over from an earlier run');
  const bridge = spawn(process.execPath, ['home/github-gateway/socket.mjs', file('api.sock')], {
    env: { NODE_USE_ENV_PROXY: '1', HTTPS_PROXY: `http://127.0.0.1:${port}`, NODE_EXTRA_CA_CERTS: file('cert.pem') },
    stdio: 'ignore',
  });
  t.after(() => {
    bridge.kill();
    proxy.close();
    proxy.closeAllConnections();
    rmSync(dir, { recursive: true, force: true });
  });

  const ask = async (path: string, headers: Record<string, string>, body = '') => {
    const request = http.request({ socketPath: file('api.sock'), method: 'POST', path, headers }).end(body);
    const [response] = (await once(request, 'response')) as [http.IncomingMessage];
    return response;
  };
  for (let tries = 0; ; tries++) {
    try {
      await ask('/', { host: 'not a host' });
      break;
    } catch (error) {
      if (tries > 100) throw error;
      await sleep(50);
    }
  }

  const answer = await ask('/graphql?a=b', { host: 'api.github.com', authorization: 'Bearer PH_github_1' }, '{"query":""}');
  assert.equal(answer.statusCode, 201);
  assert.equal(answer.headers['x-from'], 'github');
  assert.deepEqual(JSON.parse((await answer.setEncoding('utf8').toArray()).join('')), {
    method: 'POST', url: '/graphql?a=b', host: 'api.github.com', authorization: 'Bearer PH_github_1', body: '{"query":""}',
  });
  assert.deepEqual([...new Set(connects)], ['api.github.com:443']);

  // An event stream arrives as it is sent, not once it ends.
  const stream = await ask('/events', { host: 'api.github.com' });
  const [first] = await once(stream, 'data');
  assert.match(String(first), /events/);
  stream.destroy();

  assert.equal((await ask('/', { host: 'evil@api.github.com' })).statusCode, 400);
  proxy.close();
  proxy.closeAllConnections();
  const down = await ask('/user', { host: 'api.github.com' });
  assert.equal(down.statusCode, 502);
});

test('gives git the placeholder of the repository it asks about', () => {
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
  } finally {
    box[Symbol.dispose]();
  }
});
