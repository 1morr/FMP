// 票 079 試做：YouTube.js 18.3.0 包成插件；墊片沿用 2026-09-30 的實驗（src/shims.js）。
import { HeadersShim, RequestShim, ResponseShim, fetchShim } from './shims.js';
import { Innertube, Platform, Log } from 'youtubei.js/web';

const store = new Map();
class MemoryCache { cache_dir = ''; async get(k) { return store.get(k); } async set(k, v) { store.set(k, v); } async remove(k) { store.delete(k); } }
Platform.load({
  runtime: 'fmp', server: true, Cache: MemoryCache,
  sha1Hash: async () => { throw new Error('logged-in only'); },
  uuidv4: () => globalThis.crypto.randomUUID(),
  eval: () => { throw new Error('player JS is not used'); },
  fetch: fetchShim, Request: RequestShim, Response: ResponseShim, Headers: HeadersShim,
  FormData: class {}, File: class {}, ReadableStream: class {}, CustomEvent: class {},
});
Log.setLevel(Log.Level.ERROR);
let session;
const innertube = () => session ??= Innertube.create({ retrieve_player: false, timezone: 'UTC', cache: new MemoryCache() });

export async function resolveStream({ trackId, only = 'VISIONOS' }) {
  const yt = await innertube();
  const info = await yt.getBasicInfo(trackId, { client: only });
  const audio = (info.streaming_data?.adaptive_formats ?? [])
    .filter((f) => f.has_audio && !f.has_video && f.url && f.mime_type.includes('mp4a') && !f.is_drc && (f.audio_track?.audio_is_default ?? true))
    .sort((a, b) => b.bitrate - a.bitrate)[0];
  if (!audio) throw new PluginError('unsupported', `${only}:${info.playability_status?.status}`);
  return {
    client: only, url: audio.url, bitrate: audio.bitrate, codec: /codecs="([^"]+)"/.exec(audio.mime_type)?.[1],
    expiresAtMs: Number(new URL(audio.url).searchParams.get('expire')) * 1000,
    segmentBase: { initialization: `${audio.init_range.start}-${audio.init_range.end}`, indexRange: `${audio.index_range.start}-${audio.index_range.end}` },
  };
}

export async function search({ query }) {
  const yt = await innertube();
  const r = await yt.search(query, { type: 'video' });
  return { tracks: [...r.videos].filter((v) => v.type === 'Video').map((v) => ({ id: v.video_id, title: v.title.toString(), author: v.author?.name ?? '' })) };
}
