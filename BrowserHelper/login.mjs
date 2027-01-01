// stdout is a private, one-message credential channel to the parent app, not a log.
import { cookieHeader, validateSession, API } from './login-core.mjs';
console.log = console.info = console.warn = console.error = console.debug = () => {};
let browser;
let finished = false;
let phase = 'launch';
async function close() {
  if (finished) return;
  finished = true;
  await browser?.close().catch(() => {});
}
for (const signal of ['SIGTERM', 'SIGINT']) process.on(signal, async () => {
  await close(); process.exit(1);
});
// Close the owned browser if the app disappears, without touching other sessions.
const parent = process.ppid;
const orphanCheck = setInterval(() => {
  try { process.kill(parent, 0); } catch { close().finally(() => process.exit(1)); }
}, 1000);
try {
  const { launch } = await import('cloakbrowser');
  browser = await launch({ headless: false });
  phase = 'navigation';
  const context = await browser.newContext(); // In-memory, no Chrome profile import.
  const page = await context.newPage();
  await page.goto('https://app.jetkvm.com/login', { waitUntil: 'domcontentloaded', timeout: 45000 });
  phase = 'login';
  const deadline = Date.now() + 5 * 60 * 1000;
  let session;
  while (Date.now() < deadline && browser.isConnected() && context.pages().length) {
    const header = cookieHeader(await context.cookies(API + '/'));
    if (header) {
      try { if (await validateSession(header)) { session = header; break; } } catch {}
    }
    await new Promise(resolve => setTimeout(resolve, 1000));
  }
  if (!session) throw Error('login_incomplete');
  // Close before delivery; no other browser session is used or exported.
  await close();
  process.stdout.write(JSON.stringify({ version: 1, cookieHeader: session }));
} catch (error) {
  await close();
  // Fixed error codes only: never return raw browser errors, URLs or credential values.
  const code = error?.name === 'CloakBrowserLicenseError' ? 'browser_license' :
    error?.code === 'ERR_MODULE_NOT_FOUND' ? 'dependency_missing' :
    phase === 'launch' ? 'browser_launch_failed' :
    phase === 'navigation' ? 'navigation_failed' : 'login_incomplete';
  process.stdout.write(JSON.stringify({ version: 1, error: code }));
  process.exitCode = 1;
} finally {
  clearInterval(orphanCheck);
}
