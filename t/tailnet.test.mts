import { strict as assert } from 'node:assert';
import { spawnSync } from 'node:child_process';
import { chmodSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { test } from 'node:test';

const render = fileURLToPath(new URL('../tailnet/render.py', import.meta.url));
const wrapper = fileURLToPath(new URL('../scripts/tailnet.sh', import.meta.url));

function withDir(fn: (dir: string) => void) {
  const dir = mkdtempSync(join(tmpdir(), 'tailnet-'));
  try {
    fn(dir);
  } finally {
    rmSync(dir, { recursive: true, force: true });
  }
}

function stub(dir: string, name: string, body: string) {
  const path = join(dir, name);
  writeFileSync(path, `#!/bin/bash\n${body}\n`);
  chmodSync(path, 0o755);
}

test('tailnet render substitutes secrets and rejects missing keys', () => {
  withDir((dir) => {
    const source = join(dir, 'source');
    const output = join(dir, 'output');
    mkdirSync(source);
    mkdirSync(output);
    writeFileSync(join(source, 'policy.hujson.in'), '{ "src": ["@ADMIN_EMAIL@"] }\n');
    writeFileSync(join(source, 'tailnet.yaml.in'), 'tailnet: @TAILNET@\n');
    const secrets = join(dir, 'secrets.json');
    writeFileSync(secrets, JSON.stringify({ ADMIN_EMAIL: 'admin@example.com', TAILNET: 'example.com' }));

    const ok = spawnSync('python3', [render, source, output, secrets], { encoding: 'utf8' });
    assert.equal(ok.status, 0, ok.stderr);
    assert.equal(readFileSync(join(output, 'policy.hujson'), 'utf8'), '{ "src": ["admin@example.com"] }\n');
    assert.equal(readFileSync(join(output, 'tailnet.yaml'), 'utf8'), 'tailnet: example.com\n');

    writeFileSync(secrets, JSON.stringify({ ADMIN_EMAIL: 'admin@example.com' }));
    const missing = spawnSync('python3', [render, source, output, secrets], { encoding: 'utf8' });
    assert.notEqual(missing.status, 0);
    assert.match(missing.stderr, /missing secret: TAILNET/);
  });
});

test('tailnet wrapper renders templates before calling taildef', () => {
  withDir((dir) => {
    const init = spawnSync('git', ['init', '-q'], { cwd: dir, encoding: 'utf8' });
    assert.equal(init.status, 0, init.stderr);
    mkdirSync(join(dir, 'tailnet'));
    writeFileSync(join(dir, 'tailnet', 'policy.hujson.in'), '{}\n');
    writeFileSync(join(dir, 'tailnet', 'tailnet.yaml.in'), 'tailnet: @TAILNET@\n');
    writeFileSync(join(dir, 'tailnet', 'render.py'), readFileSync(render));
    stub(dir, 'sops', `echo '{"TAILNET":"example.com"}'`);
    stub(dir, 'security', 'exit 1');
    stub(dir, 'op', `
      echo "op $*" >> "$STUB_DIR/calls"
      if [ "$1" = read ]; then echo tskey-test; fi
    `);
    stub(dir, 'taildef', `
      echo "taildef $*" >> "$STUB_DIR/calls"
      echo "key=$TAILSCALE_API_KEY" >> "$STUB_DIR/calls"
      while [ $# -gt 0 ]; do
        if [ "$1" = "-f" ]; then cat "$2" >> "$STUB_DIR/calls"; shift 2; else shift; fi
      done
    `);

    const result = spawnSync('bash', [wrapper, 'plan', '-flag'], {
      cwd: dir,
      encoding: 'utf8',
      env: { ...process.env, PATH: `${dir}:${process.env.PATH}`, STUB_DIR: dir },
    });
    assert.equal(result.status, 0, result.stderr);
    const calls = readFileSync(join(dir, 'calls'), 'utf8');
    assert.match(calls, /^op read op:\/\/99 - agents\/taildef\/credential$/m);
    assert.match(calls, /^taildef plan -f .*\/tailnet\.yaml -flag$/m);
    assert.match(calls, /^key=tskey-test$/m);
    assert.match(calls, /tailnet: example\.com/);
  });
});
