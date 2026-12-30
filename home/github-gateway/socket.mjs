// The gateway for programs that call GitHub themselves instead of through gh.
//
// gh's http_unix_socket setting names a socket that takes GitHub requests as
// plain HTTP, with the real host in the Host header. T3 Code follows the same
// setting. This passes each request on over HTTPS; Node takes the gateway's
// proxy and CA from the environment (see default.nix).

import { rmSync } from 'node:fs';
import http from 'node:http';
import https from 'node:https';

const [socket] = process.argv.slice(2);

const withoutConnection = ({ connection, 'keep-alive': keepAlive, ...headers }) => headers;

const server = http.createServer((request, response) => {
  const host = request.headers.host ?? '';
  if (!/^[a-z0-9.-]+$/i.test(host)) {
    response.writeHead(400).end('The Host header names no host.\n');
    return;
  }
  const upstream = https.request(
    { host, method: request.method, path: request.url, headers: withoutConnection(request.headers) },
    (answer) => {
      response.writeHead(answer.statusCode, answer.statusMessage, withoutConnection(answer.headers));
      // Event streams send nothing for a while; let the client see the start.
      response.flushHeaders();
      answer.on('error', () => response.destroy());
      answer.pipe(response);
    },
  );
  upstream.on('error', (error) => {
    if (response.headersSent) return response.destroy();
    response.writeHead(502).end(`The GitHub gateway could not be reached: ${error.message}\n`);
  });
  response.on('close', () => upstream.destroy());
  request.pipe(upstream);
});

// A socket left behind by an earlier run would keep the address in use.
rmSync(socket, { force: true });
process.umask(0o177);
server.listen(socket);
