// 8-Bit-Symbol „GutenMorgen“ (Sonnenaufgang + Kaffeetasse): 32×32-Pixelraster → 1024×1024 PNG ohne Alpha. Aufruf: node scripts/gutenmorgen-symbol.js <ziel.png>
const zlib=require('zlib'),fs=require('fs');
const P={
 a:[0x2b,0x1b,0x54], b:[0x55,0x2a,0x7a], c:[0xa8,0x3f,0x8a], d:[0xe8,0x5d,0x6a], e:[0xff,0x8e,0x4f], f:[0xff,0xc2,0x4b],
 S:[0xff,0xe0,0x6b], s:[0xff,0xf4,0xb8], h:[0x1d,0x2b,0x53], g:[0x12,0x1c,0x3a], m:[0xf4,0xf1,0xea], n:[0xc9,0xc2,0xb8],
 k:[0x6b,0x3a,0x22], w:[0xff,0xff,0xff], r:[0xff,0x6b,0x5b], v:[0x2e,0x8b,0x57], t:[0x7e,0xd9,0x8a], x:[0x8a,0x82,0x78]
};
const N=32,G=[];
// Himmel in Bändern mit Schachbrett-Übergang (klassisches Dithering)
const baender=['a','a','a','a','b','b','b','b','c','c','c','c','d','d','d','e','e','e','f','f','f','f'];
for(let y=0;y<N;y++){G.push([]);for(let x=0;x<N;x++){const i=Math.min(y,baender.length-1);let c=baender[i];
 if(y>0&&baender[y-1]&&baender[y-1]!==c&&(x+y)%2===0)c=baender[y-1];G[y].push(c);}}
// Sterne oben
for(const [x,y] of [[4,2],[9,4],[26,1],[22,3],[29,5],[15,1],[2,6]])G[y][x]='s';
// Sonne rechts der Mitte, Radius 8, heller Kern, Strahlen ringsum
const cx=19.5,cy=21;
for(let y=0;y<N;y++)for(let x=0;x<N;x++){const d=Math.hypot(x-cx,y-cy);if(d<=8.3)G[y][x]=d<=5.6?'s':'S';}
for(const [x,y] of [[19,9],[19,10],[19,11],[11,13],[12,14],[27,13],[26,14],[8,21],[9,21],[30,21],[31,21],[29,21]])G[y][x]='S';
// Hügel (Horizont ab y≈23) dunkel, wellig
for(let x=0;x<N;x++){const top=Math.round(23.5+1.5*Math.sin((x+3)/4.5));for(let y=top;y<N;y++)G[y][x]=y>=top+3?'g':'h';}
// Tasse links vorne: Rand, Kaffee, Henkel, Herz; Untertasse
const tasse=[
 'mmmmmmmmmm...',
 'mkkkkkkkkm...',
 'mmmmmmmmmmmm.',
 'mmmmmmmmmm..m',
 'mmrrmrrmmm..m',
 'mmrrrrrmmmmm.',
 'mmmrrrmmmm...',
 '.mmmrmmmm....',
];
const tx=5,ty=22;
tasse.forEach((z,j)=>[...z].forEach((c,i)=>{if(c!=='.')G[ty+j][tx+i]=c}));
for(let j=1;j<7;j++)G[ty+j][tx]=G[ty+j][tx]==='m'?'n':G[ty+j][tx];
for(let i=0;i<12;i++)G[30][tx-1+i]='x';for(let i=0;i<10;i++)G[31][tx+i]='x';
// Dampf: drei wellige Fäden
for(const x0 of [7,10,13]){const welle=[0,0,1,1,0,0,1];for(let k=0;k<6;k++)G[20-k][x0+welle[k]]='w';}
// PNG schreiben
const SK=32,W=N*SK,raw=Buffer.alloc((W*3+1)*W);
for(let y=0;y<W;y++){raw[y*(W*3+1)]=0;for(let x=0;x<W;x++){const c=P[G[Math.floor(y/SK)][Math.floor(x/SK)]];const o=y*(W*3+1)+1+x*3;raw[o]=c[0];raw[o+1]=c[1];raw[o+2]=c[2];}}
function crc(b){let c,t=[];for(let n=0;n<256;n++){c=n;for(let k=0;k<8;k++)c=c&1?0xedb88320^(c>>>1):c>>>1;t[n]=c>>>0}let r=0xffffffff;for(const x of b)r=t[(r^x)&255]^(r>>>8);return (r^0xffffffff)>>>0}
function chunk(t,d){const l=Buffer.alloc(4);l.writeUInt32BE(d.length);const td=Buffer.concat([Buffer.from(t),d]);const c=Buffer.alloc(4);c.writeUInt32BE(crc(td));return Buffer.concat([l,td,c])}
const ihdr=Buffer.alloc(13);ihdr.writeUInt32BE(W,0);ihdr.writeUInt32BE(W,4);ihdr[8]=8;ihdr[9]=2;
fs.writeFileSync(process.argv[2],Buffer.concat([Buffer.from([137,80,78,71,13,10,26,10]),chunk('IHDR',ihdr),chunk('IDAT',zlib.deflateSync(raw,{level:9})),chunk('IEND',Buffer.alloc(0))]));
