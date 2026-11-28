const fs = require('node:fs');
const http = require('node:http');
const net = require('node:net');
const { execFileSync } = require('node:child_process');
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
const servesWeb = Boolean(process.env.UNI_PLAYWRIGHT_MODULE || process.env.UNI_TEST_SERVE_WEB === '1');
if (servesWeb) {
  fs.symlinkSync(path.join(root, 'public'), path.join(sandbox, 'public'));
  fs.appendFileSync(path.join(sandbox, 'server.js'), '\nmodule.exports = { ALLOWED_ORIGINS };\n');
}

// Drop exactly one committed ACK for marked test messages. This hook exists only
// in the isolated server process and leaves the real persistence handler intact.
const { Socket } = fromRepo('socket.io');
const ackToDrop = new WeakMap();
const droppedKeys = new Set();
const inbound = Socket.prototype._onpacket;
const outbound = Socket.prototype.packet;
Socket.prototype._onpacket = function (packet) {
  const [event, message] = packet.data || [];
  if (event === 'chat message' && message?.content?.startsWith('fidelity-confirm-') &&
      Number.isInteger(packet.id) && message.clientMessageId && !droppedKeys.has(message.clientMessageId)) {
    ackToDrop.set(this, { id: packet.id, key: message.clientMessageId });
  }
  return inbound.call(this, packet);
};
Socket.prototype.packet = function (packet, options) {
  const match = ackToDrop.get(this);
  if (match && packet.id === match.id && packet.data?.[0]?.ok && packet.data[0].messageId) {
    ackToDrop.delete(this);
    droppedKeys.add(match.key);
    setImmediate(() => this.conn.close());
    return;
  }
  return outbound.call(this, packet, options);
};

function createVoiceSample() {
  const rate = 24000;
  const wave = Buffer.alloc(44 + rate * 2);
  wave.write('RIFF');
  wave.writeUInt32LE(wave.length - 8, 4);
  wave.write('WAVEfmt ', 8);
  wave.writeUInt32LE(16, 16);
  wave.writeUInt16LE(1, 20);
  wave.writeUInt16LE(1, 22);
  wave.writeUInt32LE(rate, 24);
  wave.writeUInt32LE(rate * 2, 28);
  wave.writeUInt16LE(2, 32);
  wave.writeUInt16LE(16, 34);
  wave.write('data', 36);
  wave.writeUInt32LE(rate * 2, 40);
  for (let sample = 0; sample < rate; sample++) {
    wave.writeInt16LE(Math.round(2000 * Math.sin(2 * Math.PI * 330 * sample / rate)), 44 + sample * 2);
  }
  const source = path.join(sandbox, 'voice.wav');
  fs.writeFileSync(source, wave);
  execFileSync('/usr/bin/afconvert', ['-f', 'm4af', '-d', 'aac', source, path.join(sandbox, 'voice.m4a')]);
}
createVoiceSample();

process.env.PORT = '0';
process.env.ADMIN_ACCOUNT = 'fixture_admin';
process.env.ADMIN_PASSWORD = 'Local-Fixture-Admin-Password';
process.env.ALLOWED_ORIGINS = 'http://127.0.0.1';
process.env.UNI_CALL_STUN_URLS = '';
process.env.UNI_CALL_TURN_URLS = '';
process.env.UNI_CALL_TURN_SECRET = '';
process.env.UNI_CALL_ICE_POLICY = 'all';
const listen = http.Server.prototype.listen;
let server, allowedOrigins;
http.Server.prototype.listen = function (_port, callback) {
  server = this;
  return listen.call(this, 0, '127.0.0.1', callback);
};
try {
  ({ ALLOWED_ORIGINS: allowedOrigins } = require(path.join(sandbox, 'server.js')));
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
  if (servesWeb) allowedOrigins.push(endpoint);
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
