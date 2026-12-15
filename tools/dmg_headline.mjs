// 15 Dec 2026 (council, 2 to 1): the install window's headline in the app's own font, Schibsted Grotesk (regular for the
// quiet words, bold for "Typix" and "Applications"), same size, colours and lines as make_dmg.py draws in SF Pro Rounded.
// Renders a transparent 1320x840 PNG (the 660x420 window at 2x) with the font the live site serves.
// Usage: node tools/dmg_headline.mjs <out@2x.png>
import { launch } from '/Users/solomond/Code/Typix/QA/hands/tools/pw.mjs';
const out = process.argv[2];
const b = await launch();
const p = await b.newPage({ viewport: { width: 660, height: 420 }, deviceScaleFactor: 2 });
await p.setContent(`<style>
@font-face{font-family:SG;font-weight:400 900;src:url(https://typix.pages.dev/fonts/schibsted-grotesk-latin.woff2) format('woff2')}
html,body{margin:0;background:transparent}
p{position:absolute;left:0;right:0;margin:0;text-align:center;font:400 30px/40px SG;color:rgb(118,112,106);letter-spacing:-.005em}
b{font-weight:700;color:rgb(44,40,36)}
</style><p style="top:44px">To install, drag <b>Typix</b></p><p style="top:84px">to <b>Applications</b></p>`);
await p.evaluate(() => document.fonts.ready);
const ok = await p.evaluate(() => document.fonts.check('700 30px SG'));
if (!ok) throw new Error('Schibsted Grotesk did not load');
await p.screenshot({ path: out, omitBackground: true });
await b.close();
console.log(out);
