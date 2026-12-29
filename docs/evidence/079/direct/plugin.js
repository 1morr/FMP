// 票 079 試做：自己直接呼叫 InnerTube 的插件。只有 resolveStream 與 search 的第一頁。
import { request } from './host-post.js';

const CLIENTS = [
  { id: 101, needsVisitor: true, ua: 'Mozilla/5.0 (Macintosh; Intel Mac OS X 15_7_3) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15',
    client: { clientName: 'VISIONOS', clientVersion: '1.02', deviceMake: 'Apple', deviceModel: 'RealityDevice17,1', osName: 'visionOS', osVersion: '26.5.23O471' } },
  { id: 92, ua: 'com.google.ios.youtubeproducer/0.147.945 (iPhone16,2; U; CPU iOS 18_3_2 like Mac OS X;)',
    client: { clientName: 'IOS_PRODUCER', clientVersion: '0.147.945', deviceMake: 'Apple', deviceModel: 'iPhone16,2', osName: 'iPhone', osVersion: '18.3.2.22D82' } },
];
const WEB = { id: 1, ua: 'Mozilla/5.0', client: { clientName: 'WEB', clientVersion: '2.20260708.00.00' } };

// 匿名的 session 識別。沒有它，VISIONOS 對部分影片回 LOGIN_REQUIRED（../visitor.txt）；
// 每個回應都帶，第一次還沒有時向 visitor_id 要（不到 1 KB）。
let visitorData;
async function innertube(c, endpoint, body) {
  if (!visitorData && c.needsVisitor) await innertube(WEB, 'visitor_id', {});
  const res = await request({
    url: `https://www.youtube.com/youtubei/v1/${endpoint}?prettyPrint=false`, method: 'POST',
    headers: { 'content-type': 'application/json', 'user-agent': c.ua, 'x-youtube-client-name': String(c.id), 'x-youtube-client-version': c.client.clientVersion, ...(visitorData ? { 'x-goog-visitor-id': visitorData } : {}) },
    body: JSON.stringify({ context: { client: { hl: 'en', userAgent: c.ua, ...(visitorData ? { visitorData } : {}), ...c.client } }, ...body }),
  });
  if (res.status !== 200) throw new PluginError(res.status === 429 ? 'rate_limited' : 'network', `${endpoint} HTTP ${res.status}`);
  const json = JSON.parse(res.body);
  visitorData ??= json.responseContext?.visitorData;
  return json;
}

export async function resolveStream({ trackId, only }) {
  const tried = [];
  for (const c of CLIENTS) {
    if (only && c.client.clientName !== only) continue;
    const json = await innertube(c, 'player', { videoId: trackId, contentCheckOk: true, racyCheckOk: true });
    const audio = (json.streamingData?.adaptiveFormats ?? [])
      .filter((f) => f.url && f.mimeType.includes('mp4a') && !f.isDrc && (f.audioTrack?.audioIsDefault ?? true))
      .sort((a, b) => b.bitrate - a.bitrate)[0];
    tried.push(`${c.client.clientName}:${json.playabilityStatus?.status}`);
    if (!audio) continue;
    return {
      client: c.client.clientName, url: audio.url, bitrate: audio.bitrate, codec: /codecs="([^"]+)"/.exec(audio.mimeType)?.[1],
      expiresAtMs: Date.now() + Number(json.streamingData.expiresInSeconds) * 1000,
      segmentBase: { initialization: `${audio.initRange.start}-${audio.initRange.end}`, indexRange: `${audio.indexRange.start}-${audio.indexRange.end}` },
    };
  }
  throw new PluginError('unsupported', tried.join(' '));
}

export async function search({ query }) {
  const json = await innertube(WEB, 'search', { query, params: 'EgIQAQ==' });
  const found = [];
  const walk = (o) => { if (o && typeof o === 'object') for (const k in o) k === 'videoRenderer' ? found.push(o[k]) : walk(o[k]); };
  walk(json);
  return { tracks: found.map((v) => ({ id: v.videoId, title: v.title.runs.map((r) => r.text).join(''), author: v.ownerText?.runs?.[0]?.text ?? '' })) };
}
