// Captures the floating key-cap background of https://typix.pages.dev/login.html at the
// install-window size (660x420, rendered at 2x), with the header, sign-in card and footer hidden.
// Usage: node tools/dmg_background.mjs <out@2x.png>
import { launch, silent } from '/Users/solomond/Code/Typix/QA/hands/tools/pw.mjs';
const out = process.argv[2];
const b = await launch();
const p = await b.newPage({ viewport: { width: 660, height: 420 }, deviceScaleFactor: 2, reducedMotion: 'reduce' });
await p.addInitScript(silent());
await p.goto('https://typix.pages.dev/login.html', { waitUntil: 'load' });
await p.waitForTimeout(2500);
await p.addStyleTag({ content: 'header,footer,.auth-card{visibility:hidden!important} main.auth{position:fixed!important;inset:0!important;margin:0!important;max-width:none!important;width:auto!important;z-index:1} .auth-bg{z-index:0!important} .auth-key{animation:none!important} .auth-key:nth-child(n){display:grid!important} .auth-key:nth-child(4){--x:87%!important;--y:70%!important} .auth-key:nth-child(10){--x:82%!important}' });
await p.waitForTimeout(400);
await p.screenshot({ path: out });
await b.close();
