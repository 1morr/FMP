// 找素材：一般搜尋、超過 20 分鐘、這週上傳，各一次；第一個再翻一頁。
// 用法：node search.mjs <關鍵字> <長片關鍵字> <近期關鍵字>
import { call } from './innertube.mjs';
import { writeFileSync } from 'node:fs';
const walk = (o, k, out = []) => {
  if (o && typeof o === 'object') for (const [n, v] of Object.entries(o)) n === k ? out.push(v) : walk(v, k, out);
  return out;
};
const show = (json) => walk(json, 'videoRenderer').map((v) =>
  [v.videoId, v.lengthText?.simpleText ?? '(live?)', v.publishedTimeText?.simpleText, v.viewCountText?.simpleText, v.ownerText?.runs?.[0]?.text, v.title?.runs?.map((r) => r.text).join('')].join(' | '));
let visitor;
for (const [i, [query, params]] of [[process.argv[2], 'EgIQAQ=='], [process.argv[3], 'EgQQARgC'], [process.argv[4], 'EgQIAxAB']].entries()) {
  const r = await call('WEB', 'search', { query, params }, visitor);
  visitor ??= r.json?.responseContext?.visitorData;
  const rows = show(r.json);
  console.log(`# search HTTP ${r.status} ${r.ms}ms ${r.bytes}B items=${rows.length} set-cookie=${r.cookies} renderers=${['videoRenderer', 'lockupViewModel'].map((k) => k + ':' + walk(r.json, k).length)}`);
  console.log(rows.slice(0, 6).join('\n'));
  if (i === 0) {
    const token = walk(r.json, 'continuationCommand').find((c) => c.request === 'CONTINUATION_REQUEST_TYPE_SEARCH')?.token;
    const n = await call('WEB', 'search', { continuation: token }, visitor);
    console.log(`# next page HTTP ${n.status} ${n.ms}ms items=${show(n.json).length}`);
  }
}
if (process.env.VISITOR_FILE) writeFileSync(process.env.VISITOR_FILE, visitor ?? '');
