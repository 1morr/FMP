// 每個 client 對每首歌解析一次，再對挑中的 AAC 抓頭、中、尾各一段（每段 256 KB）。
// 用法：VISITOR_FILE=<檔> [STS=<signatureTimestamp>] node scan.mjs <client,client> <videoId,videoId>
// 印出來與寫檔的東西都不含網址、IP、visitorData；網址只留參數的名字。
import { call } from './innertube.mjs';
import { existsSync, readFileSync, writeFileSync } from 'node:fs';
const visitor = process.env.VISITOR_FILE ? readFileSync(process.env.VISITOR_FILE, 'utf8') : undefined;
const [clients, videos] = [process.argv[2].split(','), process.argv[3].split(',')];
const out = new URL('../scan.json', import.meta.url);
const all = existsSync(out) ? JSON.parse(readFileSync(out, 'utf8')) : [];
const CHUNK = 256 * 1024;

async function piece(url, range) {
  const t0 = performance.now();
  try {
    const r = await fetch(url, { headers: { range }, signal: AbortSignal.timeout(20000) });
    const n = r.status < 300 ? (await r.arrayBuffer()).byteLength : (await r.body?.cancel(), 0);
    return { range, status: r.status, bytes: n, ms: Math.round(performance.now() - t0), type: r.headers.get('content-type'), total: Number(r.headers.get('content-range')?.split('/')[1]) || null };
  } catch (e) { return { range, error: e.name }; }
}

for (const client of clients) {
  for (const video of videos) {
    const sts = process.env.STS;
    const r = await call(client, 'player', {
      videoId: video, contentCheckOk: true, racyCheckOk: true,
      ...(sts ? { playbackContext: { contentPlaybackContext: { signatureTimestamp: Number(sts), html5Preference: 'HTML5_PREF_WANTS' } } } : {}),
    }, visitor);
    const j = r.json ?? {};
    const ps = j.playabilityStatus ?? {};
    const audio = (j.streamingData?.adaptiveFormats ?? []).filter((f) => f.mimeType?.startsWith('audio/'));
    const row = {
      at: new Date().toISOString(), client, video, http: r.status, ms: r.ms, bytes: r.bytes,
      playability: ps.status, reason: ps.reason ?? null,
      lengthSeconds: Number(j.videoDetails?.lengthSeconds) || null,
      expiresInSeconds: Number(j.streamingData?.expiresInSeconds) || null,
      sabrOnly: !!j.streamingData?.serverAbrStreamingUrl && !audio.some((f) => f.url || f.signatureCipher),
      hls: !!j.streamingData?.hlsManifestUrl,
      muxed: (j.streamingData?.formats ?? []).map((f) => `${f.itag}${f.url ? '' : f.signatureCipher ? ' cipher' : ' no url'}`),
      audio: audio.map((f) => ({
        itag: f.itag, mime: f.mimeType, bitrate: f.bitrate, durationMs: Number(f.approxDurationMs), size: Number(f.contentLength),
        url: f.url ? 'plain' : f.signatureCipher ? 'cipher' : 'none', hasN: /[?&]n=/.test(f.url ?? f.signatureCipher ?? ''),
        init: f.initRange && `${f.initRange.start}-${f.initRange.end}`, index: f.indexRange && `${f.indexRange.start}-${f.indexRange.end}`,
        drc: !!f.isDrc, track: f.audioTrack ? { id: f.audioTrack.id, default: f.audioTrack.audioIsDefault } : null,
      })),
    };
    const aac = audio.filter((f) => f.url && f.mimeType.includes('mp4a') && !f.isDrc && (f.audioTrack?.audioIsDefault ?? true)).sort((a, b) => b.bitrate - a.bitrate)[0];
    if (aac) {
      const size = Number(aac.contentLength), mid = Math.floor(size / 2);
      row.picked = aac.itag;
      row.urlParams = [...new URL(aac.url).searchParams.keys()].sort().join(',');
      row.pieces = [];
      for (const range of [`bytes=0-${CHUNK - 1}`, `bytes=${mid}-${mid + CHUNK - 1}`, `bytes=${size - CHUNK}-${size - 1}`]) row.pieces.push(await piece(aac.url, range));
    }
    all.push(row);
    writeFileSync(out, JSON.stringify(all, null, 1) + '\n');
    console.log(`${client} ${video} HTTP ${r.status} ${r.ms}ms ${r.bytes}B ${ps.status}${ps.reason ? ' "' + ps.reason + '"' : ''} len=${row.lengthSeconds} exp=${row.expiresInSeconds} hls=${row.hls} sabrOnly=${row.sabrOnly} audio=[${row.audio.map((a) => `${a.itag}:${a.url}${a.hasN ? '+n' : ''}`)}]`);
    for (const p of row.pieces ?? []) console.log('   ', JSON.stringify(p));
    if (ps.status === 'LOGIN_REQUIRED' || r.status >= 400) { console.log(`  stop ${client}`); break; }
    await new Promise((d) => setTimeout(d, 1500));
  }
}
