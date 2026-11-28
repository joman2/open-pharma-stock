// SPDX-License-Identifier: GPL-3.0-or-later
// Post-build step for the PWA: writes build/web/sw.js (offline shell cache,
// versioned by a hash of the build output) and copies vercel.json next to it.
// Run after `flutter build web`: node tool/package_web.cjs
const fs = require('node:fs');
const path = require('node:path');
const crypto = require('node:crypto');

const root = path.resolve(__dirname, '..');
const output = path.join(root, 'build/web');
const walk = (dir) => fs.readdirSync(dir, { withFileTypes: true })
  .flatMap((e) => (e.isDirectory() ? walk(path.join(dir, e.name)) : [path.join(dir, e.name)]));
const files = walk(output)
  .filter((f) => !f.endsWith('sw.js') && !f.endsWith('flutter_service_worker.js') && !f.endsWith('.map') && !f.endsWith('vercel.json') && !f.includes(`${path.sep}.vercel${path.sep}`))
  .map((f) => path.relative(output, f).replaceAll('\\', '/'));
const version = crypto.createHash('sha256')
  .update(Buffer.concat(files.sort().flatMap((f) => [Buffer.from(f), fs.readFileSync(path.join(output, f))])))
  .digest('hex').slice(0, 12);
const sw = `self.addEventListener('message',e=>{if(e.data==='ACTIVATE_UPDATE')self.skipWaiting();});const CACHE='ops-shell-${version}';const FILES=${JSON.stringify(files.map((f) => '/' + f))};self.addEventListener('install',e=>e.waitUntil(caches.open(CACHE).then(c=>c.addAll(FILES.filter(p=>!p.startsWith('/ocr/')&&p!=='/box_ocr.js')))));self.addEventListener('activate',e=>e.waitUntil(caches.keys().then(keys=>Promise.all(keys.filter(k=>k.startsWith('ops-shell-')&&k!==CACHE).map(k=>caches.delete(k))))));self.addEventListener('fetch',e=>{const u=new URL(e.request.url);if(e.request.method!=='GET'||u.origin!==self.location.origin)return;if(e.request.mode==='navigate'){e.respondWith(fetch(e.request).catch(()=>caches.match('/index.html')));return;}if(FILES.includes(u.pathname))e.respondWith(caches.open(CACHE).then(c=>c.match(e.request).then(async hit=>{if(hit)return hit;const response=await fetch(e.request);if(response.ok)await c.put(e.request,response.clone());return response;})));});`;
fs.writeFileSync(path.join(output, 'sw.js'), sw);
fs.copyFileSync(path.join(root, 'vercel.json'), path.join(output, 'vercel.json'));
// Local Vercel link (gitignored) so `vercel deploy` can run from build/web.
const link = path.join(root, '.vercel');
if (fs.existsSync(link)) fs.cpSync(link, path.join(output, '.vercel'), { recursive: true });
console.log(JSON.stringify({ version, files: files.length }));
