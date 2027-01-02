// Run with: node scripts/test_wonderpick.js
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const html = fs.readFileSync(path.join(__dirname, '../App/Resources/wonderpick.html'), 'utf8');
const scripts = [...html.matchAll(/<script[^>]*>([\s\S]*?)<\/script>/g)];
for (const script of scripts) new Function(script[1]); // Both scripts parse.
const { solve, dist, RAW, dailyPool, poolParams, sampleStars, minStars } = new Function(scripts[0][1] + ';return {solve, dist, RAW, dailyPool, poolParams, sampleStars, minStars}')();
assert.equal(RAW.toFixed(10), '30.6598073314');
assert.equal(dist(15,7).map(n=>n.toFixed(5)).join(' '), '0.11937 0.34310 0.35487 0.15508 0.02585 0.00172');
const base = {M:RAW,B:4,A:.1,K:35,H:3,P:.9};
const cases = [
  [{D:31,e:2,packs:[{S:15,w:7}]}, '378.18','0.9369',2,'7.90','0.9150','0000000'],
  [{D:25,e:2,packs:[{S:15,w:4}]}, '191.65','0.8833',1,'27.98','0.9211','0043'],
  [{D:30,e:5,packs:[{S:15,w:15}]}, '657.90','0.7978',3,'187.93','0.9411','000055444444444'],
  [{D:30,e:0,packs:[{S:15,w:7},{S:20,w:15}]}, '1004.97','0.0478',9,'388.01','0.9067','4333233 / 332222222222222']
];
for (const [input,allGold,P0,L,gold,P,thresholds] of cases) {
  const r=solve({...base,...input}), o=r.opts[r.rec];
  assert.equal(r.allGold.toFixed(2),allGold);
  assert.equal(r.P0.toFixed(4),P0);
  assert.equal(o.L,L);
  assert.equal(o.gold.toFixed(2),gold);
  assert.equal(o.P.toFixed(4),P);
  assert.equal(o.r.map((x,i)=>Array.from({length:input.packs[i].w},(_,w)=>x.m[input.D][(w+1)*6]).join('')).join(' / '),thresholds);
}
// Pool count uses the measured 27/day baseline; filtering and simulation agree.
assert.equal(dailyPool(15,7,3).toFixed(1),'27.0');
assert.equal(minStars(undefined),3);
assert.equal(dailyPool(15,0,1),0);
assert.deepEqual([1,2,3,4,5].map(m=>dailyPool(15,4,m).toFixed(1)),['29.1','27.3','20.1','9.2','1.9']);
for (let m=1;m<=5;m++) {
  const s=poolParams({...base,packs:[{S:15,w:4,min:m}]});
  assert.equal(s.base,m);
  assert(Math.abs(s.M*(1-dist(15,4,m,s.base)[0])-dailyPool(15,4,m))<1e-9);
  for(const u of [0,.1,.5,.9,.999999])assert(sampleStars(u,s.base)>=m);
}
const multi=poolParams({...base,packs:[{S:15,w:4,min:1},{S:15,w:4,min:5}]});
assert.equal(multi.base,1);
assert(Math.abs(multi.M*(1-dist(15,4,5,multi.base)[0])-dailyPool(15,4,5))<1e-9);
for (const min of [1,5]) {
  const r=solve({...base,D:3,e:2,packs:[{S:15,w:4,min}]});
  assert(r.opts.length&&Number.isFinite(r.allGold));
}
assert(!html.includes('fonts.googleapis.com'));
assert(!html.includes('claude.use'));
console.log('Wonder Pick: all four deterministic regression cases and pool filter tests passed.');
