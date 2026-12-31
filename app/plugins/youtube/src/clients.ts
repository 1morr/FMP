// 向 InnerTube 自稱是哪個 client。YouTube 擋掉或改版時多半只要改這個檔。
//
// 值查自 yt-dlp 的 `yt_dlp/extractor/youtube/_base.py`（`INNERTUBE_CLIENTS`），
// 2026-12-30 的 master。它換了預設的 client，多半就是這裡也該換了。

export interface InnerTubeClient {
  /** InnerTube 在哪台主機。 */
  host: string;
  /** `X-YouTube-Client-Name`：client 的編號。 */
  id: number;
  userAgent: string;
  /** 請求內容的 `context.client`。 */
  context: { clientName: string; clientVersion: string } & Record<string, string>;
}

/**
 * 只用來解析串流（決定 0160、0161）：不登入、不要 PO token 就拿得到整首的 AAC
 * 明文網址（事實 F8）。沒有備援，被擋就停。
 */
export const IOS_PRODUCER: InnerTubeClient = {
  host: 'www.youtube.com',
  id: 92,
  userAgent:
    'com.google.ios.youtubeproducer/0.147.945 (iPhone16,2; U; CPU iOS 18_3_2 like Mac OS X;)',
  context: {
    clientName: 'IOS_PRODUCER',
    clientVersion: '0.147.945',
    deviceMake: 'Apple',
    deviceModel: 'iPhone16,2',
    osName: 'iPhone',
    osVersion: '18.3.2.22D82',
  },
};

/** 搜尋、曲目資訊、打開播放清單。 */
export const WEB: InnerTubeClient = {
  host: 'www.youtube.com',
  id: 1,
  userAgent: 'Mozilla/5.0',
  context: { clientName: 'WEB', clientVersion: '2.20260708.00.00' },
};

/** YouTube Music，只用來找排行榜與推薦歌單；有的地方不提供（事實 F48）。 */
export const WEB_REMIX: InnerTubeClient = {
  host: 'music.youtube.com',
  id: 67,
  userAgent: 'Mozilla/5.0',
  context: { clientName: 'WEB_REMIX', clientVersion: '1.20260707.12.00' },
};
