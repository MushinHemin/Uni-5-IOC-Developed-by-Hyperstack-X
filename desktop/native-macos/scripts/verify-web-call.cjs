'use strict';

const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const { randomUUID } = require('node:crypto');
const { chromium } = require(process.env.UNI_PLAYWRIGHT_MODULE || 'playwright');

const [origin, directory, direction = 'receive', nativePeerID] = process.argv.slice(2);
assert.match(origin, /^http:\/\/127\.0\.0\.1:\d+$/);
assert.ok(['receive', 'dial'].includes(direction));

function write(name, data) {
  const file = path.join(directory, name);
  fs.writeFileSync(file + '.tmp', JSON.stringify(data));
  fs.renameSync(file + '.tmp', file);
}

async function main() {
  const browser = await chromium.launch({
    executablePath: process.env.UNI_BROWSER_EXECUTABLE,
    args: ['--use-fake-device-for-media-stream', '--mute-audio']
  });
  try {
    const context = await browser.newContext({ viewport: { width: 1180, height: 740 }, deviceScaleFactor: 2 });
    await context.grantPermissions(['microphone'], { origin });
    await context.addInitScript(() => {
      const original = window.RTCPeerConnection;
      window.__resonancePeers = [];
      window.RTCPeerConnection = class extends original {
        constructor(configuration) {
          super(configuration);
          window.__resonancePeers.push(this);
        }
      };
    });
    const page = await context.newPage();
    page.setDefaultTimeout(15_000);
    await page.goto(origin);
    const account = 'rtc_web_' + randomUUID().slice(0, 8);
    await page.waitForFunction(() => socket.connected && document.getElementById('appLaunch').hidden);
    await page.evaluate(account => socket.emit('register', {
      account, username: 'Web RTC QA', password: 'Local-Fixture-Password'
    }), account);
    await page.waitForFunction(() => !!state.userId);
    write('web-ready.json', { id: await page.evaluate(() => state.userId) });

    const phase = name => page.waitForFunction(value => document.querySelector('#uniCall').dataset.phase === value, name);
    if (direction === 'receive') {
      await phase('incoming');
      if (process.env.UNI_CALL_SCREENSHOTS) await page.screenshot({ path: path.join(directory, 'web-incoming.png') });
      await page.locator('[data-call="accept"]').click();
    } else {
      await page.evaluate(id => socket.emit('open private chat', id), nativePeerID);
      await page.locator('#privateCallOpen').click();
    }
    await phase('connected');
    let metrics;
    const expires = Date.now() + 10_000;
    while (!metrics && Date.now() < expires) {
      metrics = await page.evaluate(async () => {
      const pc = window.__resonancePeers.at(-1);
      const stats = await pc.getStats();
      const inbound = [...stats.values()].find(row => row.type === 'inbound-rtp' && row.kind === 'audio');
      const outbound = [...stats.values()].find(row => row.type === 'outbound-rtp' && row.kind === 'audio');
      const codec = inbound && stats.get(inbound.codecId)?.mimeType;
      if (inbound?.packetsReceived > 4 && outbound?.packetsSent > 4 && inbound.totalAudioEnergy > 0 && codec) {
        return { receivedPackets: inbound.packetsReceived, sentPackets: outbound.packetsSent,
                 audioEnergy: inbound.totalAudioEnergy, codec };
      }
      return false;
      });
      if (!metrics) await new Promise(resolve => setTimeout(resolve, 100));
    }
    assert.ok(metrics, 'Web did not observe non-silent bidirectional RTP');
    assert.match(metrics.codec, /^audio\/opus$/i);
    write('web-media.json', metrics);
    console.log('Web decoded native media', JSON.stringify(metrics));
    if (process.env.UNI_CALL_SCREENSHOTS) await page.screenshot({ path: path.join(directory, 'web-connected.png') });
    if (direction === 'dial') {
      const limit = Date.now() + 12_000;
      const marker = path.join(directory, 'native-media.json');
      while (!fs.existsSync(marker) && Date.now() < limit) await new Promise(resolve => setTimeout(resolve, 100));
      assert.ok(fs.existsSync(marker), 'Native RTP observation did not complete');
      await page.locator('[data-call="hangup"]').click();
    }
    await phase('ended');
    await page.waitForFunction(() => __resonancePeers.every(peer => peer.signalingState === 'closed'));
    write('web-ended.json', { closed: true });
  } finally {
    await browser.close();
  }
}
main().catch(error => {
  console.error(error.message);
  process.exitCode = 1;
});
