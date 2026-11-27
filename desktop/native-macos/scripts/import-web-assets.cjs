const fs = require('node:fs');
const path = require('node:path');
const { createRequire } = require('node:module');
const project = path.resolve(__dirname, '..');
const root = path.resolve(project, '../..');
const fromRepo = createRequire(path.join(process.env.UNI_NODE_ROOT || root, 'package.json'));
const sharp = fromRepo('sharp');
const html = fs.readFileSync(path.join(root, 'public/index.html'), 'utf8');
const out = path.join(project, 'Assets');
const markers = {
  moon: 'moon-icon', sun: 'sun-icon', settings: 'class="settings-toggle-btn"',
  switch: 'class="switch-user-btn"', search: 'id="globalSearchOpen"', bell: 'id="notificationOpen"',
  back: 'id="chatHomeOpen"', home: 'id="lobbyHomeOpen"', shield: 'id="adminOpen"',
  mail: 'class="bulletin-btn"', chat: 'id="homeChatOpen"', forum: 'id="homeForumOpen"',
  workspace: 'id="homeSettingsOpen"', phone: 'id="privateCallOpen"',
  photo: 'id="imageBtn"', voice: 'id="voiceBtn"', sticker: 'id="stickerBtn"', send: 'id="send"'
};
async function run() {
  fs.mkdirSync(out, { recursive: true });
  const brand = path.join(root, 'public/assets/icons/uni-icon.svg');
  await sharp(brand).resize(1024, 1024).png().toFile(path.join(out, 'brand.png'));
  await Promise.all(Object.entries(markers).map(async ([name, marker]) => {
    const index = html.indexOf(marker, html.indexOf('<body'));
    const svg = name === 'moon' || name === 'sun' ? html.slice(html.lastIndexOf('<svg', index), index + 900) : html.slice(index);
    const content = /<svg[^>]*>([\s\S]*?)<\/svg>/.exec(svg)?.[1];
    if (!content) throw new Error('Missing Uni SVG for ' + marker);
    const icon = '<svg xmlns="http://www.w3.org/2000/svg" width="96" height="96" viewBox="0 0 24 24" fill="none" stroke="#000" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round">' + content + '</svg>';
    await sharp(Buffer.from(icon)).png().toFile(path.join(out, 'icon-' + name + '.png'));
  }));
}
run().catch(err => { console.error(err.message); process.exitCode = 1; });
