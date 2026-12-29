// VISIONOS 不帶 visitorData 時近期那首拿不到：看它回什麼；再看 visitor_id 端點給不給匿名的 visitorData，
// 用它解析另外兩首（不拿同一首換身分重試）。
import { call } from './innertube.mjs';
import { writeFileSync } from 'node:fs';
const show = (label, r) => { const p = r.json?.playabilityStatus ?? {}; const a = (r.json?.streamingData?.adaptiveFormats ?? []).filter((f) => f.mimeType.startsWith('audio/')); console.log(`${label} | HTTP ${r.status} ${r.ms}ms ${r.bytes}B | ${p.status} | ${p.reason ?? ''} | audio=${a.length} plain=${a.filter((f) => f.url).length} | visitorData in response=${!!r.json?.responseContext?.visitorData}`); };
const [a, v] = await Promise.all([
  call('VISIONOS', 'player', { videoId: '0wCBO6iRuTA', contentCheckOk: true, racyCheckOk: true }),
  call('WEB', 'visitor_id', {}),
]);
show('no visitorData, 0wCBO6iRuTA', a);
const visitor = v.json?.responseContext?.visitorData;
console.log(`visitor_id | HTTP ${v.status} ${v.ms}ms ${v.bytes}B | got visitorData=${!!visitor}`);
if (visitor) for (const id of ['j18CiYM9fXg', '7iKXQY3PoiE']) show(`visitor_id's visitorData, ${id}`, await call('VISIONOS', 'player', { videoId: id, contentCheckOk: true, racyCheckOk: true }, visitor));
