'use strict';

// Performance harness: real browser and Electron project, isolated endpoint and profile.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const { execFileSync } = require('node:child_process');
const { performance } = require('node:perf_hooks');
const { chromium, _electron } = require(process.env.UNI_PLAYWRIGHT_MODULE);

const [mode, endpoint, outputArgument] = process.argv.slice(2);
assert(['web', 'electron'].includes(mode));
assert(/^http:\/\/127\.0\.0\.1:\d+$/.test(endpoint));
const output = path.resolve(outputArgument);
fs.mkdirSync(output);
const profile = path.join(output, 'profile');
fs.mkdirSync(profile);
const project = path.resolve(__dirname, '../..', 'macos');
const wait = ms => new Promise(resolve => setTimeout(resolve, ms));
const stats = { mode, endpoint, viewport: null, idle: [], runs: [], frameIntervalsMs: [], errors: [] };

function rows() {
  return execFileSync('/bin/ps', ['-axo', 'pid=,ppid=,rss=,%cpu=,command='], { encoding: 'utf8' })
    .split('\n').flatMap(line => {
      const match = /^\s*(\d+)\s+(\d+)\s+(\d+)\s+([\d.]+)\s+(.*)$/.exec(line);
      return match ? [{ pid: +match[1], parent: +match[2], rss: +match[3], cpu: +match[4], command: match[5] }] : [];
    });
}
function sample(root) {
  const processes = rows();
  const pids = new Set([root]);
  let oldSize = 0;
  while (pids.size !== oldSize) {
    oldSize = pids.size;
    for (const process of processes) if (pids.has(process.parent)) pids.add(process.pid);
  }
  const matched = processes.filter(p => pids.has(p.pid));
  return { rssMiB: matched.reduce((a, p) => a + p.rss, 0) / 1024,
           cpuPct: matched.reduce((a, p) => a + p.cpu, 0), processes: matched.length };
}
async function pageFor(app, prefix) {
  for (let i = 0; i < 100; i++) {
    const matching = app.windows().find(page => page.url().startsWith(prefix));
    if (matching) return matching;
    await wait(100);
  }
  throw Error('Electron renderer missing');
}

async function scroll(page) {
  return page.evaluate(async () => {
    const list = document.querySelector('#messages');
    const range = list.scrollHeight - list.clientHeight;
    if (range < 1000) throw Error('Insufficient scroll range');
    const samples = [];
    const end = performance.now() + 1450;
    let previous;
    await new Promise(resolve => {
      function tick(at) {
        if (previous !== undefined) samples.push(at - previous);
        previous = at;
        const progress = 1 - Math.max(0, end - at) / 1450;
        list.scrollTop = Math.round(range * (.5 + .5 * Math.cos(progress * 4 * Math.PI)));
        if (at < end) requestAnimationFrame(tick); else resolve();
      }
      requestAnimationFrame(tick);
    });
    return samples;
  });
}

async function main() {
  let page, app, context, pid;
  const started = performance.now();
  try {
    if (mode === 'web') {
      context = await chromium.launchPersistentContext(profile, {
        executablePath: process.env.UNI_BROWSER_EXECUTABLE, headless: false,
        viewport: { width: 1180, height: 740 }, deviceScaleFactor: 2,
        colorScheme: 'light', args: ['--window-size=1220,850']
      });
      page = context.pages()[0] || await context.newPage();
      await page.goto(endpoint, { waitUntil: 'domcontentloaded' });
      pid = rows().find(p => p.command.includes('--user-data-dir=' + profile) && !p.command.includes('--type=') &&
                             p.command.includes('Microsoft Edge'))?.pid;
      stats.version = await page.evaluate(() => navigator.userAgent);
    } else {
      const entry = path.join(profile, 'bench-entry.cjs');
      fs.writeFileSync(path.join(profile, 'connection.json'), JSON.stringify({
        origin: endpoint, background: false, notifications: false,
        bounds: { x: 130, y: 80, width: 1180, height: 740 }
      }));
      fs.writeFileSync(entry, "const {app} = require('electron');\n" +
                        'app.setName("Uni Electron Benchmark");\n' +
                        'app.commandLine.appendSwitch("force-device-scale-factor", "2");\n' +
                        'app.setPath("userData",' + JSON.stringify(profile) + ');\n' +
                        'require(' + JSON.stringify(path.join(project,'src/main.cjs')) + ');\n');
      app = await _electron.launch({ executablePath: process.env.UNI_ELECTRON_EXECUTABLE, args: [entry], timeout: 20000 });
      pid = app.process().pid;
      page = await pageFor(app, endpoint);
      await page.setViewportSize({ width: 1180, height: 740 });
      await page.emulateMedia({ colorScheme: 'light' });
      const cdp = await page.context().newCDPSession(page);
      await cdp.send('Emulation.setDeviceMetricsOverride', {
        width: 1180, height: 740, screenWidth: 1180, screenHeight: 740,
        deviceScaleFactor: 2, mobile: false
      });
      stats.version = await app.evaluate(() => process.versions.electron);
    }
    assert(pid, 'app PID required for process sampling');
    await page.bringToFront();
    page.on('pageerror', error => stats.errors.push(error.name));
    await page.waitForFunction(() => socket.connected && document.querySelector('#appLaunch').hidden);
    stats.launchToLoginMs = performance.now() - started;
    await page.locator('#accountInput').fill('native_alpha');
    await page.locator('#passwordInput').fill('Local-Fixture-Password');
    await page.click('#authSubmit');
    await page.waitForFunction(() => state.view === 'home' && !document.body.classList.contains('is-page-transitioning'));
    await page.waitForFunction(() => NapaCrystal?.status().renderPath === 'webgl1-to-2d');
    stats.launchToHomeMs = performance.now() - started;
    stats.viewport = await page.evaluate(() => [innerWidth, innerHeight, devicePixelRatio]);
    await page.screenshot({ path: path.join(output, 'home.png') });
    for (let i = 0; i < 8; i++) {
      await wait(2000);
      stats.idle.push(sample(pid));
    }

    for (let i = 0; i < 6; i++) {
      const toLobby = i ? '#backToLobby' : '#homeChatOpen';
      await page.click(toLobby);
      await page.waitForFunction(() => state.view === 'lobby' && !document.body.classList.contains('is-page-transitioning'));
      const row = i % 3 === 0 ? page.locator('#privateList button').filter({ hasText: 'Beta Aurora' }).first() :
                                page.locator('#roomList button').filter({ hasText: 'UniIOC World Channel' }).first();
      const startedRoom = performance.now();
      await row.click();
      await page.waitForFunction(() => state.view === 'chat' && document.querySelectorAll('#messages .message-row').length >= 299);
      const loaded = performance.now() - startedRoom;
      const loadedRows = await page.locator('#messages .message-row').count();
      stats.runs.push({ historyMs: loaded, rows: loadedRows, mode: i % 3 === 0 ? 'private' : 'group' });
      const frameIntervals = await scroll(page);
      stats.frameIntervalsMs.push(...frameIntervals);
      if (i === 1) await page.screenshot({ path: path.join(output, 'group.png') });
      if (i === 0) await page.screenshot({ path: path.join(output, 'private.png') });
      const draft = 'Aurora controlled ' + mode + ' ' + (i + 1);
      await page.locator('#input').fill(draft);
      const sentAt = performance.now();
      await page.locator('#input').press('Enter');
      await page.waitForFunction(text => Array.from(document.querySelectorAll("#messages .content")).some(el => el.textContent === text), draft);
      stats.runs[i].echoMs = performance.now() - sentAt;
    }
    const warm = performance.now();
    await page.click('#chatHomeOpen');
    await page.waitForFunction(() => state.view === 'lobby' || state.view === 'home');
    if (await page.evaluate(() => state.view === 'lobby')) await page.click('#lobbyHomeOpen');
    await page.waitForFunction(() => state.view === 'home' && !document.body.classList.contains('is-page-transitioning'));
    stats.warmReturnHomeMs = performance.now() - warm;
    stats.completed = true;
  } finally {
    fs.writeFileSync(path.join(output, 'metrics.json'), JSON.stringify(stats, null, 2));
    if (app) await app.close();
    if (context) await context.close();
  }
}

main().catch(error => { console.error(error.message); process.exitCode = 1; });
