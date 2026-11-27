// Start an isolated copy of Uni with deterministic synthetic load. Never load the repository's .env.
const fs = require('node:fs');
const path = require('node:path');
const http = require('node:http');
const { DatabaseSync } = require('node:sqlite');
const { createRequire } = require('node:module');

const [scratchArgument, portArgument] = process.argv.slice(2);
const root = path.resolve(__dirname, '../../..');
const port = Number(portArgument);
if (!scratchArgument || !Number.isInteger(port) || port < 1024 || port > 65535) {
  throw Error('Usage: aurora-fixture.cjs NEW_DIRECTORY PORT');
}
const scratch = path.resolve(scratchArgument);
fs.mkdirSync(scratch, { mode: 0o700 });
const deps = path.resolve(process.env.UNI_NODE_ROOT || root);
for (const name of ['server.js', 'package.json', 'lib/uni-call.js']) {
  const target = path.join(scratch, name);
  fs.mkdirSync(path.dirname(target), { recursive: true });
  fs.copyFileSync(path.join(root, name), target);
}
fs.symlinkSync(path.join(deps, 'node_modules'), path.join(scratch, 'node_modules'));
fs.symlinkSync(path.join(root, 'public'), path.join(scratch, 'public'));

const origin = 'http://127.0.0.1:' + port;
const password = 'Local-Fixture-Password';
Object.assign(process.env, {
  PORT: String(port), ALLOWED_ORIGINS: origin,
  ADMIN_ACCOUNT: 'fixture_admin', ADMIN_PASSWORD: 'Local-Fixture-Admin-Password'
});
const listen = http.Server.prototype.listen;
let server;
http.Server.prototype.listen = function (_port, callback) {
  server = this;
  return listen.call(this, port, '127.0.0.1', callback);
};
try { require(path.join(scratch, 'server.js')); }
finally { http.Server.prototype.listen = listen; }

const fromRepo = createRequire(path.join(deps, 'package.json'));
const { io } = require(path.join(path.dirname(fromRepo.resolve('socket.io')), '..', 'client-dist', 'socket.io.js'));
const wait = (socket, event) => new Promise((resolve, reject) => {
  const timer = setTimeout(() => reject(Error('timeout: ' + event)), 8000);
  socket.once(event, value => { clearTimeout(timer); resolve(value); });
});
async function register(account, username) {
  const socket = io(origin, { transports: ['websocket'], reconnection: false, autoConnect: false });
  const connected = wait(socket, 'connect');
  socket.connect();
  await connected;
  const result = wait(socket, 'authSuccess');
  socket.emit('register', { account, username, password });
  return { socket, user: (await result).user };
}
async function seed() {
  const a = await register('native_alpha', 'Alpha Aurora');
  const b = await register('native_beta', 'Beta Aurora');
  const c = await register('native_peer', 'Aurora Peer');
  const ids = [a.user.id, b.user.id].sort();
  const database = new DatabaseSync(path.join(scratch, 'beluga-chat.sqlite'));
  const write = database.prepare(`INSERT INTO messages(id, room_id, type, user_id, username, avatar, content, created_at)
    VALUES (?, ?, 'text', ?, ?, ?, ?, ?)`);
  database.exec('BEGIN');
  try {
    for (const [room, count, phase] of [['club-91', 940, '群聊'], ['dm:' + ids.join(':'), 340, '私聊']]) {
      for (let n = 0; n < count; n++) {
        const author = n % 2 === 0 ? a.user : b.user;
        const text = `Aurora ${phase} ${String(n + 1).padStart(4, '0')} · ` +
          (['同步测试与 Unicode ✨。', ' Sonoma 背景、折射和列表测试。', '混合短消息和跨行内容。\n第二行用于滚动验收。'][n % 3]).repeat(1 + (n % 5));
        write.run(`aurora:${phase}:${n}`, room, author.id, author.displayName, author.displayName[0],
                  text, new Date(Date.UTC(2026, 9, 15) + n * 3500).toISOString());
      }
    }
    database.exec('COMMIT');
  } catch (error) {
    database.exec('ROLLBACK');
    throw error;
  } finally {
    database.close();
  }
  a.socket.disconnect();
  // Keep two peers present so the lobby, private chat and live broadcasts all use real server state.
  await Promise.all([b, c].map(({ socket }) => {
    const joined = wait(socket, 'room joined');
    socket.emit('join room', 'club-91');
    return joined;
  }));
  console.log('READY ' + origin);
}
server.once('listening', () => seed().catch(error => {
  console.error(error.message);
  process.exit(1);
}));
