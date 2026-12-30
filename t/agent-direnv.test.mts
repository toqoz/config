import { strict as assert } from 'node:assert';
import { spawnSync } from 'node:child_process';
import { chmodSync, mkdtempSync, mkdirSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { test, type TestContext } from 'node:test';

const loader = fileURLToPath(new URL('../home/zsh/agent-direnv.zsh', import.meta.url));

// The part of .zshenv that decides which agents load direnv there.
function zshenv() {
  const nix = readFileSync(new URL('../home/zsh/default.nix', import.meta.url), 'utf8');
  const block = nix.match(/^ *if \[\[[^\n]*T3CODE_THREAD_ID[^\n]*\n[^\n]*agent-direnv\.zsh[^\n]*\n *fi$/m);
  assert.ok(block, 'home/zsh/default.nix has the condition for loading direnv');
  return block[0].replace('${./agent-direnv.zsh}', `'${loader}'`).replaceAll("''${", '${');
}

// Two projects, each with a `tool` of its own on PATH and a variable.
function setup(t: TestContext) {
  const root = mkdtempSync(join(tmpdir(), 'agent-direnv-'));
  t.after(() => rmSync(root, { recursive: true, force: true }));
  const env: NodeJS.ProcessEnv = {
    ...process.env,
    ZDOTDIR: root,
    XDG_DATA_HOME: join(root, 'data'),
    XDG_CONFIG_HOME: join(root, 'config'),
  };
  for (const name of Object.keys(env)) {
    if (/^(DIRENV_|T3CODE_|CLAUDE)/.test(name)) delete env[name];
  }
  for (const name of ['a', 'b']) {
    mkdirSync(join(root, name, 'bin'), { recursive: true });
    writeFileSync(join(root, name, 'bin/tool'), `#!/bin/sh\necho tool-${name}\n`);
    chmodSync(join(root, name, 'bin/tool'), 0o755);
    writeFileSync(join(root, name, '.envrc'), `PATH_add bin\nexport PROJECT=${name}\n`);
    const allow = spawnSync('direnv', ['allow', join(root, name)], { env, encoding: 'utf8' });
    assert.equal(allow.status, 0, allow.stderr);
  }
  writeFileSync(join(root, '.zshenv'), zshenv());
  const run = (dir: string, script: string, extra: NodeJS.ProcessEnv = {}) => {
    const result = spawnSync('zsh', ['-c', script], { cwd: join(root, dir), env: { ...env, ...extra }, encoding: 'utf8' });
    assert.equal(result.status, 0, result.stderr);
    return result.stdout.trim().split('\n');
  };
  return { env, run };
}

const show = 'print -r -- "${PROJECT-none} $(tool 2>/dev/null || echo none)"';

test('Codex in T3 Code follows direnv through .zshenv', (t) => {
  const { run } = setup(t);
  const script = `${show}; cd ../b; ${show}; cd ..; ${show}`;
  assert.deepEqual(run('a', script, { T3CODE_THREAD_ID: 'test' }), ['a tool-a', 'b tool-b', 'none none']);
});

test('Claude Code follows direnv although it resets PATH before each command', (t) => {
  const { env, run } = setup(t);
  for (const thread of [{}, { T3CODE_THREAD_ID: 'test' }]) {
    const command = (dir: string, script: string) =>
      run(dir, `export PATH="$RESET_PATH"\n${readFileSync(loader, 'utf8')}\n${script}`, {
        ...thread,
        CLAUDE_ENV_FILE: loader,
        RESET_PATH: env.PATH,
      });
    assert.deepEqual(command('a', show), ['a tool-a']);
    assert.deepEqual(command('a', `cd ../b; ${show}`), ['b tool-b']);
    assert.deepEqual(command('b', show), ['b tool-b']);
    assert.deepEqual(command('.', show), ['none none']);
  }
});

test('other non-interactive shells do not load direnv', (t) => {
  const { run } = setup(t);
  assert.deepEqual(run('a', show), ['none none']);
});
