const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');

const endpoint = new URL(process.env.UNI_QA_ORIGIN);
if (endpoint.protocol !== 'http:' || endpoint.hostname !== '127.0.0.1' ||
    !endpoint.port || endpoint.port === '3200') {
  throw new Error('A separate Uni fixture on a loopback port is required.');
}
const { webkit } = require(process.env.UNI_PLAYWRIGHT_MODULE || 'playwright');
const output = path.resolve(process.argv[2]);
const viewport = { width: Number(process.env.UNI_QA_WIDTH || 1180), height: Number(process.env.UNI_QA_HEIGHT || 740) };
const theme = process.env.UNI_QA_THEME || 'light';
fs.mkdirSync(output, { recursive: true });
const shots = [];
const account = 'native_alpha';
const password = 'Local-Fixture-Password';

async function run() {
  const browser = await webkit.launch();
  try {
    const context = await browser.newContext({
      viewport, deviceScaleFactor: 2, colorScheme: theme,
      recordVideo: { dir: path.join(output, 'video'), size: viewport }
    });
    const page = await context.newPage();
    const recording = page.video();
    page.setDefaultTimeout(9000);
    const settle = async () => page.waitForTimeout(540);
    const capture = async (name, ids) => {
      await page.screenshot({ path: path.join(output, name + '.png') });
      shots.push({ name, ids });
    };

    await page.goto(endpoint.href);
    await page.locator('#appLaunch[hidden]').waitFor({ state: 'attached' });
    await capture('B02-W01-login', ['U008', 'U010', 'U011', 'U012', 'U014', 'U016']);
    const styles = await page.evaluate(() => {
      function properties(node, names) {
        const style = getComputedStyle(node);
        return Object.fromEntries(names.map(name => [name, style.getPropertyValue(name)]));
      }
      const elements = ['.login-panel', '#accountInput', '#authSubmit', '.home-card', '.home-status-card', '.message-menu', '.reaction-picker'];
      const names = ['width','height','min-height','font-size','font-weight','line-height','padding','gap','border-radius','color','background-color','box-shadow','backdrop-filter','animation-duration','animation-timing-function','animation-delay','transform-origin'];
      return Object.fromEntries(elements.map(selector => [selector, properties(document.querySelector(selector), names)]));
    });

    const authRun = page.evaluate(() => new Promise(resolve => {
      const form = document.querySelector('#loginForm');
      const rows = [];
      const start = performance.now();
      function sample(now) {
        const style = getComputedStyle(form);
        rows.push({ ms: now - start, opacity: +style.opacity, matrix: style.transform,
          nickname: !document.querySelector('#usernameInput').hidden,
          animation: form.getAnimations().map(animation => ({
            name: animation.animationName, time: animation.currentTime,
            progress: animation.effect.getComputedTiming().progress
          })) });
        if (now - start < 800) requestAnimationFrame(sample);
        else resolve(rows);
      }
      requestAnimationFrame(sample);
    }));
    await page.locator('#registerTab').dispatchEvent('click');
    await page.waitForTimeout(90);
    await page.locator('#loginTab').dispatchEvent('click');
    await page.waitForTimeout(90);
    await page.locator('#registerTab').dispatchEvent('click');
    fs.writeFileSync(path.join(output, 'B02-W02-auth-trace.json'), JSON.stringify(await authRun, null, 2));
    await capture('B02-W02-register', ['U013', 'A070', 'I001', 'I002']);

    await page.locator('#loginTab').click();
    await page.locator('#accountInput').fill(account);
    await page.locator('#accountInput').press('Enter');
    assert.equal(await page.evaluate(() => document.activeElement.id), 'passwordInput');
    await page.locator('#passwordInput').fill('Wrong-Test-Password');
    await page.locator('#passwordInput').press('Enter');
    await page.locator('#loginError').getByText('账号或密码不对').waitFor();
    await capture('B02-W03-rejected', ['U015', 'I006', 'I008']);
    await page.locator('#passwordInput').fill(password);
    await page.locator('#passwordInput').press('Enter');
    await page.locator('body.view-home').waitFor({ state: 'attached' });
    await settle();
    await capture('B02-W04-home', ['U017','U018','U019','U020','U021','U022','U023','A019','A072','A073','A074']);
    await page.locator('#homeChatOpen').hover();
    await page.waitForTimeout(290);
    await capture('B02-W05-home-hover', ['A012', 'A071']);
    await page.locator('#homeChatOpen').click();
    await page.locator('#roomList').getByText('UniIOC World Channel',{exact:true}).click();
    const bubble = page.locator('#messages .message-row .bubble').last();
    await bubble.click({ button: 'right' });
    await page.locator('#messageMenu').getByRole('button', { name: '朗读' }).waitFor();
    await capture('B02-W06-message-menu', ['U045','U121','I033','A061']);
    await page.keyboard.press('Escape');
    await bubble.locator('.reaction-trigger').click();
    await page.locator('#reactionPicker').getByText('👍',{exact:true}).waitFor();
    await capture('B02-W07-reaction', ['U046','I038','A095']);
    await context.close();
    await recording.saveAs(path.join(output, 'B02-Web.webm'));
    fs.writeFileSync(path.join(output, 'web-evidence.json'), JSON.stringify({ viewport, theme, shots, styles }, null, 2));
  } finally {
    await browser.close();
  }
}

run().catch(error => { console.error(error); process.exitCode = 1; });
