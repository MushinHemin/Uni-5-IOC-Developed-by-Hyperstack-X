const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const { configuration, fixtureCredentials } = require('./studio-config.cjs');

const targets = {
  'auth-form': '#loginForm',
  'home-card-0': '#homeChatOpen',
  'home-card-1': '#homeForumOpen',
  'home-card-2': '#homeSettingsOpen',
  'home-status': '.home-status-card',
  'message-menu': '#messageMenu',
  reaction: '#reactionPicker'
};

async function captureWeb({ endpoint, output, viewport, theme }) {
  const credentials = fixtureCredentials();
  const { webkit } = require(process.env.UNI_PLAYWRIGHT_MODULE || 'playwright');
  const browser = await webkit.launch();
  fs.mkdirSync(output, { recursive: true });
  try {
    const ctx = await browser.newContext({ viewport, deviceScaleFactor: 2, colorScheme: theme,
      recordVideo: { dir: path.join(output, 'tmp-video'), size: viewport } });
    const page = await ctx.newPage();
    const video = page.video();
    page.setDefaultTimeout(8500);
    await page.goto(endpoint.href);
    await page.locator('#appLaunch[hidden]').waitFor({ state: 'attached' });
    await page.evaluate(selectors => {
      const records = [];
      const samples = [];
      let caseID = 'setup';
      let eventLabel = '';
      const clock = document.createElement('canvas');
      clock.width = 114;
      clock.height = 10;
      clock.style.cssText='position:fixed;left:40px;bottom:4px;width:114px;height:10px;z-index:2147483646;pointer-events:none';
      document.body.appendChild(clock);
      const paint = clock.getContext('2d');
      window.uniStudio = {
        records, samples,
        phase(id) { caseID=id; records.push({case:id,id:'case-start',type:'state',ms:performance.now()}); },
        label(id) { eventLabel=id; }
      };
      for (const type of ['mousedown','mouseup','click','contextmenu','keydown']) {
        addEventListener(type, e => {
          if (!eventLabel || !e.isTrusted) return;
          const trigger = ['click','contextmenu','keydown'].includes(type);
          records.push({case:caseID,id:eventLabel,type:'input',event:type,ms:e.timeStamp,dispatchMs:performance.now(),trigger});
        }, true);
      }
      for (const type of ['animationstart','animationend','animationcancel','animationiteration']) {
        addEventListener(type, event => {
          const id=Object.keys(selectors).find(key=>event.target.matches(selectors[key]));
          if (id) records.push({case:caseID,id,type,ms:event.timeStamp,name:event.animationName,
            animationMs:event.elapsedTime*1000});
        },true);
      }
      const nodes=Object.entries(selectors).map(([id,selector])=>[id,document.querySelector(selector)]);
      const frame = timestamp => {
        const tick=Math.floor(timestamp/4);
        for(let i=0;i<19;i++){
          const bit=i<4?(0b1010>>(3-i))&1:(tick>>(18-i))&1;
          paint.fillStyle=bit?'white':'black';
          paint.fillRect(i*6,0,6,10);
        }
        if(caseID!=='setup'){
          for(const [id,node] of nodes){
            if(!node.getClientRects().length || node.closest('[hidden]')) continue;
            const style=getComputedStyle(node);
            const m=new DOMMatrixReadOnly(style.transform);
            const animation=node.getAnimations().find(item=>item.animationName);
            const rect=node.getBoundingClientRect();
            samples.push({case:caseID,id,ms:timestamp,opacity:+style.opacity,y:m.m42,scale:m.a,
              active:animation?.playState==='running',animationMs:animation?.currentTime??null,
              rect:[rect.x,rect.y,rect.width,rect.height]});
          }
        }
        requestAnimationFrame(frame);
      };
      requestAnimationFrame(frame);
    }, targets);
    const snapshot = name => page.screenshot({path:path.join(output,name+'.png'),timeout:3000});
    const phase = id => page.evaluate(value=>window.uniStudio.phase(value),id);
    const pause = ms => page.waitForTimeout(ms);
    const input = async (locator, label, button='left') => {
      const box=await locator.boundingBox();
      assert(box, label+' is not visible');
      await page.evaluate(id=>window.uniStudio.label(id),label);
      await page.mouse.click(box.x+box.width/2,box.y+box.height/2,{button});
    };
    const escape = async label => {
      await page.evaluate(id=>window.uniStudio.label(id),label);
      await page.keyboard.press('Escape');
    };
    const showRegister = label => input(page.locator('#registerTab'),label);
    const showLogin = label => input(page.locator('#loginTab'),label);
    await snapshot('auth');
    await phase('auth-normal');
    await showRegister('show-register'); await pause(350); await snapshot('register');
    await showLogin('show-login'); await pause(350);
    await phase('auth-repeat');
    await showRegister('repeat-register-1'); await pause(90);
    await showLogin('repeat-login'); await pause(90);
    await showRegister('repeat-register-2'); await pause(350);
    await showLogin('reset-login');
    await page.locator('#accountInput').fill(credentials.account);
    await page.locator('#passwordInput').fill(credentials.password);
    await pause(300);
    await phase('home-normal');
    await input(page.locator('#authSubmit'),'login-submit');
    await page.locator('body.view-home').waitFor({state:'attached'});
    await pause(730); await snapshot('home');
    await phase('home-return');
    await input(page.locator('#homeChatOpen'),'leave-home');
    await page.locator('body.view-lobby:not(.is-page-transitioning)').waitFor({state:'attached'});
    await pause(600);
    await input(page.locator('#lobbyHomeOpen'),'return-home');
    await page.locator('body.view-home').waitFor({state:'attached'});
    await pause(680);
    await input(page.locator('#homeChatOpen'),'open-lobby');
    await page.locator('body.view-lobby:not(.is-page-transitioning)').waitFor({state:'attached'});
    const group=page.locator('#roomList').getByText('UniIOC World Channel',{exact:true});
    await group.waitFor();
    await input(group,'open-group');
    await page.locator('body.view-chat:not(.is-page-transitioning)').waitFor({state:'attached'});
    const bubble=page.locator('[data-message-id="aurora:群聊:939"] .bubble');
    await bubble.waitFor(); await pause(600);
    const menu = label => input(bubble,label,'right');
    const reaction = label => input(bubble.locator('.reaction-trigger'),label);
    await phase('menu-normal');
    await menu('open-menu'); await pause(280);
    await page.locator('#messageMenu').waitFor(); await snapshot('menu');
    await escape('close-menu'); await pause(260);
    await phase('menu-repeat');
    await menu('repeat-menu-1'); await pause(62);
    await escape('interrupt-menu'); await pause(62);
    await menu('repeat-menu-2'); await pause(260);
    await escape('reset-menu'); await pause(260);
    await phase('reaction-normal');
    await reaction('open-reaction'); await pause(280);
    await page.locator('#reactionPicker').waitFor(); await snapshot('reaction');
    await escape('close-reaction'); await pause(260);
    await phase('reaction-repeat');
    await reaction('repeat-reaction-1'); await pause(62);
    await escape('interrupt-reaction'); await pause(62);
    await reaction('repeat-reaction-2'); await pause(310);
    await escape('reset-reaction'); await pause(260);
    const data=await page.evaluate(()=>({
      records:window.uniStudio.records,samples:window.uniStudio.samples,
      states:{registration:!document.querySelector('#usernameInput').hidden,menu:!document.querySelector('#messageMenu').hidden,
        reaction:!document.querySelector('#reactionPicker').hidden}
    }));
    fs.writeFileSync(path.join(output,'web-trace.json'),JSON.stringify({engine:'WebKit',clock:'performance.now',
      markerQuantumMs:4,window:viewport,theme,...data},null,2));
    await ctx.close();
    await video.saveAs(path.join(output,'web.webm'));
  } finally {
    await browser.close();
  }
}

if (require.main === module) captureWeb(configuration(process.argv[2])).catch(error=>{
  console.error(error); process.exitCode=1;
});
module.exports = { captureWeb };
