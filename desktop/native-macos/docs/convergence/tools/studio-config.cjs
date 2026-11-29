const path = require('node:path');

function configuration(output, env = process.env) {
  const origin = env.UNI_STUDIO_ORIGIN || env.UNI_QA_ORIGIN;
  if (!origin) throw new Error('Set the isolated fixture URL.');
  const endpoint = new URL(origin);
  if (endpoint.protocol !== 'http:' || endpoint.hostname !== '127.0.0.1' || endpoint.username ||
      endpoint.password || endpoint.pathname !== '/' || endpoint.search || endpoint.hash ||
      Number(endpoint.port) <= 1023 || endpoint.port === '3200') {
    throw new Error('A separate Uni fixture on a loopback port is required.');
  }
  function dimension(value, fallback, min, max) {
    const number = Number(value || fallback);
    if (!Number.isInteger(number) || number < min || number > max) throw new Error('Viewport out of range.');
    return number;
  }
  const viewport = {
    width: dimension(env.UNI_QA_WIDTH, 1180, 720, 1600),
    height: dimension(env.UNI_QA_HEIGHT, 740, 500, 1000)
  };
  return { endpoint, output: path.resolve(output), viewport,
    theme: env.UNI_QA_THEME === 'dark' ? 'dark' : 'light' };
}
function fixtureCredentials(env = process.env) {
  const { UNI_STUDIO_ACCOUNT: account, UNI_STUDIO_PASSWORD: password } = env;
  if (!account || !password) throw new Error('Provide a test-only UNI_STUDIO_ACCOUNT and UNI_STUDIO_PASSWORD.');
  return { account, password };
}

module.exports = { configuration, fixtureCredentials };
