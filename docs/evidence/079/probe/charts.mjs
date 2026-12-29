// 榜頁連到的公開播放清單，匿名打開看有沒有曲名、頻道、時長、封面。用法：node charts.mjs <browseId>
import { call } from './innertube.mjs';
const r = await call('WEB', 'browse', { browseId: process.argv[2] });
const find = (o, k, out = []) => { if (o && typeof o === 'object') for (const [n, v] of Object.entries(o)) n === k ? out.push(v) : find(v, k, out); return out; };
// 榜名、id 與曲名看得出這台機器在哪個地區，只印欄位有沒有與筆數。
console.log(`HTTP ${r.status}`);
const old = find(r.json, 'playlistVideoRenderer');
const lock = find(r.json, 'lockupViewModel');
console.log(`playlistVideoRenderer:${old.length} lockupViewModel:${lock.length}`);
for (const v of old.slice(0, 3)) console.log(Object.keys(v).join());
for (const v of lock.slice(0, 3)) console.log(`${v.contentType} title=${!!v.metadata?.lockupMetadataViewModel?.title?.content} metadata=${find(v.metadata, 'content').length} badges=${find(v, 'thumbnailBadgeViewModel').length}`);
