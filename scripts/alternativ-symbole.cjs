// Alternative App-Symbole (nur GutenMorgen): ressourcen/symbole/<Name>.svg → Symbol<Name>.appiconset (1024, ohne Alpha)
// + Vorschau<Name>.imageset (180) für die Auswahl in der App. Aufruf: NODE_PATH=<dir mit @resvg/resvg-js> node scripts/alternativ-symbole.cjs
const fs = require('fs'), path = require('path'), zlib = require('zlib');
const { Resvg } = require('@resvg/resvg-js');
const quelle = path.join(__dirname, '../ressourcen/symbole'), ziel = path.join(__dirname, '../ressourcen/Assets.xcassets');
function crc(b){let c,t=[];for(let n=0;n<256;n++){c=n;for(let k=0;k<8;k++)c=c&1?0xedb88320^(c>>>1):c>>>1;t[n]=c>>>0}let r=0xffffffff;for(const x of b)r=t[(r^x)&255]^(r>>>8);return (r^0xffffffff)>>>0}
function chunk(t,d){const l=Buffer.alloc(4);l.writeUInt32BE(d.length);const td=Buffer.concat([Buffer.from(t),d]);const c=Buffer.alloc(4);c.writeUInt32BE(crc(td));return Buffer.concat([l,td,c])}
// RGBA → RGB-PNG (App-Symbole dürfen keinen Alphakanal haben)
function png(svg, w) {
  const r = new Resvg(svg, { fitTo: { mode: 'width', value: w }, background: '#000' }).render(), px = r.pixels;
  const raw = Buffer.alloc((w * 3 + 1) * w);
  for (let y = 0; y < w; y++) { raw[y * (w * 3 + 1)] = 0; for (let x = 0; x < w; x++) { const i = (y * w + x) * 4, o = y * (w * 3 + 1) + 1 + x * 3; raw[o] = px[i]; raw[o + 1] = px[i + 1]; raw[o + 2] = px[i + 2]; } }
  const h = Buffer.alloc(13); h.writeUInt32BE(w, 0); h.writeUInt32BE(w, 4); h[8] = 8; h[9] = 2;
  return Buffer.concat([Buffer.from([137,80,78,71,13,10,26,10]), chunk('IHDR', h), chunk('IDAT', zlib.deflateSync(raw, { level: 9 })), chunk('IEND', Buffer.alloc(0))]);
}
const namen = fs.readdirSync(quelle).filter(f => f.endsWith('.svg')).map(f => f.slice(0, -4)).sort();
for (const n of namen) {
  const svg = fs.readFileSync(path.join(quelle, n + '.svg'));
  const a = path.join(ziel, `Symbol${n}.appiconset`), v = path.join(ziel, `Vorschau${n}.imageset`);
  fs.mkdirSync(a, { recursive: true }); fs.mkdirSync(v, { recursive: true });
  fs.writeFileSync(path.join(a, `${n}-1024.png`), png(svg, 1024));
  fs.writeFileSync(path.join(a, 'Contents.json'), JSON.stringify({ images: [{ filename: `${n}-1024.png`, idiom: 'universal', platform: 'ios', size: '1024x1024' }], info: { author: 'xcode', version: 1 } }));
  fs.writeFileSync(path.join(v, `${n}.png`), png(svg, 180));
  fs.writeFileSync(path.join(v, 'Contents.json'), JSON.stringify({ images: [{ filename: `${n}.png`, idiom: 'universal' }], info: { author: 'xcode', version: 1 } }));
}
console.log(namen.map(n => 'Symbol' + n).join(' '));
