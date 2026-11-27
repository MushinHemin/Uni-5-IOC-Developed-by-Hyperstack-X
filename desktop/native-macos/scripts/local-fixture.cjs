const fs = require('node:fs');
const http = require('node:http');
const net = require('node:net');
const { randomUUID } = require('node:crypto');
const path = require('node:path');
const { createRequire } = require('node:module');

const [root, dependencies, sandbox] = process.argv.slice(2);
const fromRepo = createRequire(path.join(dependencies, 'package.json'));
const files = ['server.js', 'package.json', 'lib/uni-call.js'];
for (const name of files) {
  const to = path.join(sandbox, name);
  fs.mkdirSync(path.dirname(to), { recursive: true });
  fs.copyFileSync(path.join(root, name), to);
}
fs.symlinkSync(path.join(dependencies, 'node_modules'), path.join(sandbox, 'node_modules'));

process.env.PORT = '0';
process.env.ADMIN_ACCOUNT = 'fixture_admin';
process.env.ADMIN_PASSWORD = 'Local-Fixture-Admin-Password';
process.env.ALLOWED_ORIGINS = 'http://127.0.0.1';
const listen = http.Server.prototype.listen;
let server;
http.Server.prototype.listen = function (_port, callback) {
  server = this;
  return listen.call(this, 0, '127.0.0.1', callback);
};
try {
  require(path.join(sandbox, 'server.js'));
} finally {
  http.Server.prototype.listen = listen;
}

const { io } = require(path.join(path.dirname(fromRepo.resolve('socket.io')), '..', 'client-dist', 'socket.io.js'));
function waitFor(socket, event) {
  return new Promise((resolve, reject) => {
    const timer = setTimeout(() => reject(new Error('Timeout: ' + event)), 3000);
    socket.once(event, payload => { clearTimeout(timer); resolve(payload); });
  });
}

async function createAccounts() {
  const endpoint = 'http://127.0.0.1:' + server.address().port;
  const seed = io(endpoint, { transports: ['websocket'], reconnection: false });
  try {
    await waitFor(seed, 'connect');
    for (const [account, username] of [['native_alpha', 'Alpha Native'], ['native_beta', 'Beta Native']]) {
      const result = waitFor(seed, 'authSuccess');
      seed.emit('register', { account, username, password: 'Local-Fixture-Password' });
      await result;
    }
  } finally {
    seed.disconnect();
  }
  const peers = new Set();
  const proxy = net.createServer(client => {
    const destination = net.createConnection({ host: '127.0.0.1', port: server.address().port });
    peers.add(client);
    client.on('error', () => destination.destroy());
    destination.on('error', () => client.destroy());
    client.on('close', () => { peers.delete(client); destination.destroy(); });
    destination.on('close', () => client.destroy());
    client.pipe(destination).pipe(client);
  });
  await new Promise(resolve => proxy.listen(0, '127.0.0.1', resolve));
  const key = randomUUID();
  const control = http.createServer((req, res) => {
    if (req.method === 'POST' && req.url === '/' + key) {
      const count = peers.size;
      for (const client of peers) client.destroy();
      res.end(String(count));
    } else {
      res.writeHead(404).end();
    }
  });
  await new Promise(resolve => control.listen(0, '127.0.0.1', resolve));
  console.log('PROXY http://127.0.0.1:' + proxy.address().port);
  console.log('CONTROL http://127.0.0.1:' + control.address().port + '/' + key);
  console.log('READY ' + endpoint);
}

server.once('listening', () => {
  createAccounts().catch(error => {
    console.error(error.message);
    process.exitCode = 1;
    server.close();
  });
});
