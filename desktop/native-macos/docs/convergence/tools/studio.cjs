const fs = require('node:fs');
const path = require('node:path');
const { execFileSync, spawn } = require('node:child_process');
const { configuration, fixtureCredentials } = require('./studio-config.cjs');
const { captureWeb } = require('./capture-studio-web.cjs');
const pause = ms => new Promise(resolve => setTimeout(resolve, ms));

function runProcess(executable, args, options) {
  const child = spawn(executable, args, options);
  const result = new Promise((resolve, reject) => {
    child.once('error', reject);
    child.once('exit', (status, signal) => resolve({ status, signal }));
  });
  return { child, result };
}

async function waitFor(condition, until, diagnostic) {
  while (!condition()) {
    if (process.hrtime.bigint() > until) throw new Error(diagnostic);
    await pause(35);
  }
}

async function captureNative({ endpoint, output, viewport, theme }, app) {
  const plist = path.join(app, 'Contents/Info.plist');
  const identifier = execFileSync('/usr/bin/plutil', ['-extract', 'CFBundleIdentifier', 'raw', plist], { encoding: 'utf8' }).trim();
  if (identifier !== 'com.hyperstackx.uni.native.convergence.studio') throw new Error('Use the Studio QA build.');
  fs.mkdirSync(output, { recursive: true });
  const binary = path.join(app, 'Contents/MacOS/UniNative');
  const program = runProcess(binary, ['-napa-theme', theme, '-napa-remember', 'NO'], {
    stdio: ['ignore', 'inherit', 'inherit'],
    env: { ...process.env, UNI_STUDIO_ORIGIN: endpoint.origin, UNI_STUDIO_OUTPUT: output,
      UNI_STUDIO_WIDTH: String(viewport.width), UNI_STUDIO_HEIGHT: String(viewport.height),
      UNI_STUDIO_THEME: theme }
  });
  const duration = BigInt(30) * 1_000_000_000n;
  const deadline = process.hrtime.bigint() + duration;
  const helloFile = path.join(output, 'native-window.json');
  const traceFile = path.join(output, 'native-trace.json');
  let recorder;
  try {
    await waitFor(() => fs.existsSync(helloFile) || fs.existsSync(traceFile), deadline, 'Studio window unavailable');
    if (!fs.existsSync(helloFile)) throw new Error(fs.readFileSync(traceFile, 'utf8'));
    const { pid, windowID } = JSON.parse(fs.readFileSync(helloFile));
    if (pid !== program.child.pid || !Number.isInteger(windowID) || windowID <= 0) throw new Error('Unexpected Studio window.');
    const screen = '/usr/sbin/screencapture';
    recorder = runProcess(screen, ['-x', '-o', '-v', '-V', '16', '-l', String(windowID), path.join(output, 'native.mov')], { stdio: 'ignore' });
    await pause(250);
    fs.closeSync(fs.openSync(path.join(output, 'capture-ready'), 'wx'));
    const handled = new Set();
    await waitFor(() => {
      for (const file of fs.readdirSync(output)) {
        if (!/^[a-z-]+\.request$/.test(file) || handled.has(file)) continue;
        const destination = path.join(output, file.replace(/\.request$/, '.png'));
        execFileSync(screen, ['-x', '-o', '-l', String(windowID), destination], { stdio: 'ignore', timeout: 3000 });
        if (fs.statSync(destination).size < 1024) throw new Error('Window capture was empty.');
        handled.add(file);
      }
      return fs.existsSync(traceFile);
    }, deadline, 'Native sequence did not finish.');
    const data = JSON.parse(fs.readFileSync(traceFile));
    if (data.error) throw new Error(data.error);
    if (handled.size !== 5) throw new Error('Five screenshots were expected.');
    const state = await program.result;
    if (state.status !== 0) throw new Error('Studio exited unsuccessfully.');
    const video = await recorder.result;
    if (video.status !== 0 || !fs.existsSync(path.join(output, 'native.mov'))) throw new Error('Window-only recording did not complete.');
  } finally {
    if (program.child.exitCode === null && !program.child.killed) program.child.kill();
    if (recorder?.child.exitCode === null && !recorder.child.killed) recorder.child.kill('SIGINT');
  }
}

async function main() {
  const [app, folder, mode='both'] = process.argv.slice(2);
  if (!app || !folder || !['both','web','native'].includes(mode)) {
    throw new Error('Usage: node studio.cjs studio.app NEW_OUTPUT [both|web|native]');
  }
  fixtureCredentials();
  const config = configuration(folder);
  fs.mkdirSync(config.output, { recursive: !fs.existsSync(config.output) });
  if (fs.readdirSync(config.output).length) throw new Error('The output folder must be empty.');
  if (mode !== 'native') await captureWeb({ ...config, output: path.join(config.output, 'web') });
  if (mode !== 'web') await captureNative({ ...config, output: path.join(config.output, 'native') }, path.resolve(app));
}
if (require.main === module) main().catch(error => { console.error(error); process.exitCode = 1; });
