// 票 079：直接呼叫 InnerTube 的最小寫法，Node 內建的 fetch，沒有依賴。
// 匿名：不帶 cookie，也不帶 PO token。client 的值照 yt-dlp `_base.py`（2026-12-30 的 master）。
export const CLIENTS = {
  VISIONOS: {
    id: 101,
    ua: 'Mozilla/5.0 (Macintosh; Intel Mac OS X 15_7_3) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15',
    client: { clientName: 'VISIONOS', clientVersion: '1.02', deviceMake: 'Apple', deviceModel: 'RealityDevice17,1', osName: 'visionOS', osVersion: '26.5.23O471' },
  },
  IOS_PRODUCER: {
    id: 92,
    ua: 'com.google.ios.youtubeproducer/0.147.945 (iPhone16,2; U; CPU iOS 18_3_2 like Mac OS X;)',
    client: { clientName: 'IOS_PRODUCER', clientVersion: '0.147.945', deviceMake: 'Apple', deviceModel: 'iPhone16,2', osName: 'iPhone', osVersion: '18.3.2.22D82' },
  },
  IOS: {
    id: 5,
    ua: 'com.google.ios.youtube/21.26.4 (iPhone16,2; U; CPU iOS 18_3_2 like Mac OS X;)',
    client: { clientName: 'IOS', clientVersion: '21.26.4', deviceMake: 'Apple', deviceModel: 'iPhone16,2', osName: 'iPhone', osVersion: '18.3.2.22D82' },
  },
  ANDROID_VR: {
    id: 28,
    ua: 'com.google.android.apps.youtube.vr.oculus/1.65.10 (Linux; U; Android 12L; eureka-user Build/SQ3A.220605.009.A1) gzip',
    client: { clientName: 'ANDROID_VR', clientVersion: '1.65.10', deviceMake: 'Oculus', deviceModel: 'Quest 3', androidSdkVersion: 32, osName: 'Android', osVersion: '12L' },
  },
  TV_SAMSUNG: {
    id: 7,
    ua: 'Mozilla/5.0 (SMART-TV; Linux; Tizen 2.4.0) AppleWebKit/538.1 (KHTML, like Gecko) Version/2.4.0 TV Safari/538.1',
    client: { clientName: 'TVHTML5', clientVersion: '5.20260707', deviceMake: 'Samsung', deviceModel: 'UKS9800', osName: 'Tizen', osVersion: '2.4.0' },
  },
  WEB: { id: 1, ua: 'Mozilla/5.0', client: { clientName: 'WEB', clientVersion: '2.20260708.00.00' } },
};

export async function call(name, endpoint, body, visitorData) {
  const c = CLIENTS[name];
  const t0 = performance.now();
  const res = await fetch(`https://www.youtube.com/youtubei/v1/${endpoint}?prettyPrint=false`, {
    method: 'POST',
    headers: {
      'content-type': 'application/json',
      'user-agent': c.ua,
      'x-youtube-client-name': String(c.id),
      'x-youtube-client-version': c.client.clientVersion,
      ...(visitorData ? { 'x-goog-visitor-id': visitorData } : {}),
    },
    body: JSON.stringify({
      context: { client: { hl: 'en', userAgent: c.ua, ...(visitorData ? { visitorData } : {}), ...c.client } },
      ...body,
    }),
    signal: AbortSignal.timeout(20000),
  });
  const text = await res.text();
  let json = null;
  try { json = JSON.parse(text); } catch { /* 不是 JSON 就照狀態碼看 */ }
  return { status: res.status, ms: Math.round(performance.now() - t0), bytes: text.length, json, cookies: res.headers.getSetCookie().length };
}
