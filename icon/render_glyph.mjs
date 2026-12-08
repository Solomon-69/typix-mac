// Renders icon/glyph.svg (the Typix logo without its dark tile) to a transparent PNG.
// Usage: node render_glyph.mjs <out.png> <size>
import { readFileSync } from 'node:fs';
import { launch } from '/Users/solomond/Code/Typix/QA/hands/tools/pw.mjs';
const [out, size = '824'] = process.argv.slice(2);
const svg = readFileSync(new URL('./glyph.svg', import.meta.url), 'utf8');
const b = await launch(); const p = await b.newPage({ viewport: { width: +size, height: +size } });
await p.setContent(`<style>html,body{margin:0;background:transparent}svg{display:block;width:${size}px;height:${size}px}</style>${svg}`);
await p.screenshot({ path: out, omitBackground: true });
await b.close();
