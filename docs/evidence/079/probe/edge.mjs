// 票 080 會碰到的情況：看不了的影片回什麼、匿名拿不拿得到榜。各一次請求，不抓媒體。
import { call, CLIENTS } from './innertube.mjs';
import { readFileSync } from 'node:fs';
const visitor = process.env.VISITOR_FILE ? readFileSync(process.env.VISITOR_FILE, 'utf8') : undefined;
CLIENTS.WEB_REMIX = { id: 67, ua: 'Mozilla/5.0', client: { clientName: 'WEB_REMIX', clientVersion: '1.20260707.12.00' } };
const player = async (label, client, videoId) => {
  const r = await call(client, 'player', { videoId, contentCheckOk: true, racyCheckOk: true }, visitor);
  const p = r.json?.playabilityStatus ?? {}, s = r.json?.streamingData ?? {};
  const plain = (s.adaptiveFormats ?? []).filter((f) => f.mimeType.startsWith('audio/') && f.url).length;
  return `${label} | ${client} | HTTP ${r.status} | ${p.status} | ${p.reason ?? ''} | ${(p.messages ?? []).join(' ')} | isLive=${!!r.json?.videoDetails?.isLive} plainAudio=${plain} hls=${!!s.hlsManifestUrl}`;
};
const count = (o, k) => o && typeof o === 'object' ? Object.entries(o).reduce((n, [x, v]) => n + (x === k ? 1 : 0) + count(v, k), 0) : 0;
const browse = async (client, browseId, extra = {}) => {
  const r = await call(client, 'browse', { browseId, ...extra }, visitor);
  const kinds = ['musicCarouselShelfRenderer', 'musicTwoRowItemRenderer', 'musicResponsiveListItemRenderer', 'playlistVideoRenderer', 'lockupViewModel', 'videoRenderer'].map((k) => `${k}:${count(r.json, k)}`).join(' ');
  return { json: r.json, line: `browse ${browseId} | ${client} | HTTP ${r.status} ${r.bytes}B | ${r.json?.error?.message ?? ''} ${kinds}` };
};
const jobs = [
  player('made for kids', 'VISIONOS', 'XqZsoesa55w'), player('made for kids', 'IOS_PRODUCER', 'XqZsoesa55w'),
  player('live now', 'VISIONOS', 'jfKfPfyJRdk'), player('no such video', 'VISIONOS', 'aaaaaaaaaaa'),
  browse('WEB_REMIX', 'FEmusic_charts').then(({ json, line }) => {
    // 榜頁裡連到的播放清單：影片榜是公開的播放清單。
    const ids = [...new Set(JSON.stringify(json).match(/"VLPL[\w-]+"/g) ?? [])];
    return `${line}\n  chart playlists: ${ids.length}`;
  }),
];
for (const r of await Promise.allSettled(jobs)) console.log(r.value ?? r.reason);
