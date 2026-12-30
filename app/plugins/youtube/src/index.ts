// YouTube 插件：自己呼叫 InnerTube（決定 0161），全程匿名。插件能力：search、
// resolveStream、trackInfo、charts。實測的依據在 docs/evidence/079、080。
//
// 回應裡的 visitorData（匿名的 session 識別）不留、不送回去：被要求驗證時不換
// 身分（決定 0160），不帶它也都拿得到。曲目 id 就是影片 id。

import { IOS_PRODUCER, WEB, WEB_REMIX, type InnerTubeClient } from './clients';
import { checkPlayable, textOf, type PlayerResponse, type Text } from './playability';

const VIDEO_ID = /^[\w-]{11}$/;

/**
 * 搜尋的 `params`：只要影片，加上排序。沒有「最新發布」：2026-12-30 實測，那個
 * 參數回來的順序和綜合排序一樣。
 */
const SEARCH_PARAMS: Partial<Record<SearchSort, string>> = {
  relevance: 'EgIQAQ==',
  viewCount: 'CAMSAhAB',
};

/** 最近幾次搜尋的下一頁權杖，鍵是排序加關鍵字；`tokens[n]` 打開第 n 頁。 */
const searches = new Map<string, (string | undefined)[]>();
const KEPT_SEARCHES = 8;

export async function search({
  query,
  sort,
  page = 1,
}: SearchRequest): Promise<SearchResponse> {
  const params = SEARCH_PARAMS[sort ?? 'relevance'] ?? SEARCH_PARAMS.relevance;
  const key = `${params} ${query}`;
  const tokens = searches.get(key) ?? [];
  remember(searches, key, tokens, KEPT_SEARCHES);
  // InnerTube 沒有頁碼，下一頁的權杖在上一頁裡。引擎重開過就從最近的一頁走過去。
  let at = page;
  while (at > 1 && tokens[at] === undefined) at--;
  for (; ; at++) {
    const { tracks, next } = searchPage(
      await innerTube(
        WEB,
        'search',
        at === 1 ? { query, params } : { continuation: tokens[at] },
      ),
    );
    tokens[at + 1] = next;
    if (at === page) return { tracks, isEnd: next === undefined };
    if (next === undefined) return { tracks: [], isEnd: true };
  }
}

interface SearchPage {
  contents?: {
    twoColumnSearchResultsRenderer?: {
      primaryContents?: { sectionListRenderer?: { contents?: SearchSection[] } };
    };
  };
  onResponseReceivedCommands?: {
    appendContinuationItemsAction?: { continuationItems?: SearchSection[] };
  }[];
}

interface SearchSection {
  itemSectionRenderer?: { contents?: { videoRenderer?: VideoRenderer }[] };
  continuationItemRenderer?: {
    continuationEndpoint?: { continuationCommand?: { token?: unknown } };
  };
}

function searchPage(json: unknown): { tracks: PluginTrack[]; next?: string } {
  const page = json as SearchPage;
  const sections =
    page.contents?.twoColumnSearchResultsRenderer?.primaryContents?.sectionListRenderer
      ?.contents ??
    page.onResponseReceivedCommands?.find((c) => c.appendContinuationItemsAction)
      ?.appendContinuationItemsAction?.continuationItems;
  if (!Array.isArray(sections)) {
    throw new PluginError('parse_failure', 'search without sections');
  }
  const token = sections
    .map((s) => s?.continuationItemRenderer?.continuationEndpoint?.continuationCommand?.token)
    .find((t) => typeof t === 'string');
  return {
    // 結果之間夾著廣告與推薦的區塊，只要影片。
    tracks: tracksOf(
      sections
        .flatMap((s) => s?.itemSectionRenderer?.contents ?? [])
        .flatMap((item) => (item?.videoRenderer ? [item.videoRenderer] : [])),
      videoTrack,
    ),
    next: token as string | undefined,
  };
}

interface VideoRenderer {
  videoId?: unknown;
  title?: Text;
  ownerText?: Text;
  /** 直播中與還沒首播的沒有。 */
  lengthText?: Text;
  /** 直播中的是「… watching」，不算播放數。 */
  viewCountText?: Text;
}

function videoTrack(video: VideoRenderer): PluginTrack {
  return track({
    id: video.videoId,
    title: textOf(video.title),
    author: textOf(video.ownerText),
    duration: textOf(video.lengthText),
    views: textOf(video.viewCountText),
  });
}

/**
 * 逐筆讀，讀不懂的略過，一筆壞的不拖累其他的。有影片卻一筆都讀不懂，是 YouTube
 * 改了格式。
 */
function tracksOf<T>(videos: T[], read: (video: T) => PluginTrack): PluginTrack[] {
  const tracks = videos.flatMap((video) => {
    try {
      return [read(video)];
    } catch {
      return [];
    }
  });
  if (videos.length > 0 && tracks.length === 0) {
    throw new PluginError('parse_failure', `none of ${videos.length} videos can be read`);
  }
  return tracks;
}

/** 搜尋與排行榜共用：兩邊的格式不同，內容一樣是這幾段文字。 */
function track(video: {
  id: unknown;
  title: unknown;
  author?: string;
  duration?: string;
  views?: string;
}): PluginTrack {
  const { id, title } = video;
  if (typeof id !== 'string' || !VIDEO_ID.test(id) || typeof title !== 'string') {
    throw new PluginError('parse_failure', 'a video without an id or a title');
  }
  return {
    id,
    title,
    author: video.author ?? '',
    durationMs: parseDuration(video.duration),
    // 320×180，每支影片都有、沒有黑邊；hq720 是 1280×720，太舊的影片沒有，宿主
    // 會退回小的。都用固定的網址，不用回應裡帶簽名的。
    coverUrl: `https://i.ytimg.com/vi/${id}/mqdefault.jpg`,
    coverLargeUrl: `https://i.ytimg.com/vi/${id}/hq720.jpg`,
    playCount: parseViews(video.views),
    url: `https://www.youtube.com/watch?v=${id}`,
  };
}

/** 給過的網址；只留在記憶體，IP 不寫 log。 */
interface Given {
  /** 網址綁在哪個 IP。 */
  ip?: string;
  expiresAtMs?: number;
  /** 上一條被拒絕才換來的，IP 沒變。 */
  lastChance: boolean;
}

const given = new Map<string, Given>();
const KEPT_GIVEN = 64;

export async function resolveStream({
  trackId,
  refused = false,
}: ResolveStreamRequest): Promise<ResolveStreamResponse> {
  const last = given.get(trackId);
  const player = (await innerTube(IOS_PRODUCER, 'player', {
    videoId: videoId(trackId),
    contentCheckOk: true,
    racyCheckOk: true,
  })) as PlayerResponse;
  checkPlayable(player);
  const audio = bestAac(player.streamingData?.adaptiveFormats);
  if (audio === undefined) {
    // 剛播完、還在轉檔的直播。
    if (player.videoDetails?.isLiveContent === true) {
      throw new PluginError('unavailable_live', 'a live stream without audio yet');
    }
    // 說可以播卻不給網址：YouTube 不讓這個 client 直接抓了（事實 F8 的 SABR）。
    throw new PluginError('source_blocked', 'playable, but no AAC with a URL');
  }
  const expire = Number(queryParam(audio.url, 'expire'));
  const expiresAtMs = expire > 0 ? expire * 1000 : undefined;
  const ip = queryParam(audio.url, 'ip');
  // 第一次被拒絕可能只是那一條壞了，換一條；同一個 IP 又被拒絕才是被擋。
  const lastChance = refused && !changedSince(last, ip);
  if (lastChance && last?.lastChance === true) {
    throw new PluginError('source_blocked', 'the media host refuses its own URL');
  }
  remember(given, trackId, { ip, expiresAtMs, lastChance }, KEPT_GIVEN);
  return {
    url: audio.url,
    expiresAtMs,
    codec: /codecs="([^"]+)"/.exec(audio.mimeType)?.[1],
    bitrate: audio.bitrate,
    segmentBase: audio.segmentBase,
    blockedIfRefused: lastChance,
  };
}

/**
 * 上次的網址被拒絕有別的解釋：它過期了，或這台機器換了網路（網址綁著要它的
 * IP）。看不出 IP 時當成沒換。
 */
function changedSince(last: Given | undefined, ip: string | undefined): boolean {
  if (last?.expiresAtMs !== undefined && last.expiresAtMs <= Date.now()) return true;
  return last?.ip !== undefined && ip !== undefined && last.ip !== ip;
}

interface AacFormat {
  url: string;
  mimeType: string;
  bitrate: number;
  segmentBase?: { initialization: string; indexRange: string };
}

/**
 * 位元率最高的 AAC：四個平台都播得了（事實 M5）。長片另有一條壓縮過音量的
 * （`isDrc`）、多語言的影片有配音，都跳過。
 */
function bestAac(formats: unknown): AacFormat | undefined {
  const found: AacFormat[] = [];
  for (const format of Array.isArray(formats) ? formats : []) {
    const { url, mimeType, bitrate, isDrc, audioTrack, initRange, indexRange } =
      (format ?? {}) as {
        url?: unknown;
        mimeType?: unknown;
        bitrate?: unknown;
        isDrc?: unknown;
        audioTrack?: { audioIsDefault?: unknown };
        initRange?: unknown;
        indexRange?: unknown;
      };
    if (
      typeof url === 'string' &&
      typeof mimeType === 'string' &&
      /^audio\/mp4\b.*mp4a/.test(mimeType) &&
      typeof bitrate === 'number' &&
      isDrc !== true &&
      audioTrack?.audioIsDefault !== false
    ) {
      const initialization = byteRange(initRange);
      const index = byteRange(indexRange);
      found.push({
        url,
        mimeType,
        bitrate,
        segmentBase:
          initialization && index ? { initialization, indexRange: index } : undefined,
      });
    }
  }
  return found.sort((a, b) => b.bitrate - a.bitrate)[0];
}

function byteRange(range: unknown): string | undefined {
  const { start, end } = (range ?? {}) as { start?: unknown; end?: unknown };
  const text = `${start}-${end}`;
  return /^\d+-\d+$/.test(text) ? text : undefined;
}

function queryParam(url: string, name: string): string | undefined {
  const value = new RegExp(`[?&]${name}=([^&#]+)`).exec(url)?.[1];
  return value === undefined ? undefined : decodeURIComponent(value);
}

export async function trackInfo({
  trackId,
}: TrackInfoRequest): Promise<TrackInfoResponse> {
  const page = (await innerTube(WEB, 'next', { videoId: videoId(trackId) })) as WatchPage;
  const contents = page.contents?.twoColumnWatchNextResults?.results?.results?.contents;
  const primary = contents?.find((c) => c.videoPrimaryInfoRenderer)?.videoPrimaryInfoRenderer;
  if (primary === undefined) {
    throw new PluginError('unavailable', 'a watch page without the video');
  }
  const secondary = contents?.find(
    (c) => c.videoSecondaryInfoRenderer,
  )?.videoSecondaryInfoRenderer;
  const like = primary.videoActions?.menuRenderer?.topLevelButtons?.find(
    (b) => b.segmentedLikeDislikeButtonViewModel,
  )?.segmentedLikeDislikeButtonViewModel;
  // 直播中的那個數字是正在看的人數。
  const views = primary.viewCount?.videoViewCountRenderer;
  const description = secondary?.attributedDescription?.content;
  // 評論數只有「2.4M」這種約略的，畫面會寫成完整的數字，所以不給。
  return {
    publishedAtMs: parseDate(textOf(primary.dateText)),
    playCount: views?.isLive === true ? undefined : digits(views?.originalViewCount),
    likeCount: digits(like?.likeCountEntity?.likeCountIfIndifferentNumber),
    description: typeof description === 'string' ? description : undefined,
  };
}

interface WatchPage {
  contents?: {
    twoColumnWatchNextResults?: { results?: { results?: { contents?: WatchSection[] } } };
  };
}

interface WatchSection {
  videoPrimaryInfoRenderer?: {
    viewCount?: { videoViewCountRenderer?: { originalViewCount?: unknown; isLive?: unknown } };
    dateText?: Text;
    videoActions?: {
      menuRenderer?: {
        topLevelButtons?: {
          segmentedLikeDislikeButtonViewModel?: {
            likeCountEntity?: { likeCountIfIndifferentNumber?: unknown };
          };
        }[];
      };
    };
  };
  videoSecondaryInfoRenderer?: { attributedDescription?: { content?: unknown } };
}

/**
 * YouTube Music 的榜頁連到公開的播放清單，依網路位置決定是哪個地區的；打開第一張
 * 有 100 首。
 */
export async function charts({ limit }: ChartsRequest): Promise<ChartsResponse> {
  const page = (await innerTube(WEB_REMIX, 'browse', {
    browseId: 'FEmusic_charts',
  })) as ChartsPage;
  const browseId = (sectionsOf(page.contents?.singleColumnBrowseResultsRenderer) ?? [])
    .flatMap((s) => s?.musicCarouselShelfRenderer?.contents ?? [])
    .map((c) => c?.musicTwoRowItemRenderer?.navigationEndpoint?.browseEndpoint?.browseId)
    .find((id) => typeof id === 'string' && id.startsWith('VLPL'));
  if (browseId === undefined) {
    throw new PluginError('parse_failure', 'the charts page links to no playlist');
  }
  const list = (await innerTube(WEB, 'browse', { browseId })) as ChartsPage;
  const videos = (sectionsOf(list.contents?.twoColumnBrowseResultsRenderer) ?? [])
    .flatMap((s) => s?.itemSectionRenderer?.contents ?? [])
    .flatMap((c) => (c?.lockupViewModel ? [c.lockupViewModel] : []))
    .filter((v) => v.contentType === 'LOCKUP_CONTENT_TYPE_VIDEO');
  return { tracks: tracksOf(videos, lockupTrack).slice(0, limit) };
}

interface ChartsPage {
  contents?: {
    singleColumnBrowseResultsRenderer?: Tabs;
    twoColumnBrowseResultsRenderer?: Tabs;
  };
}

interface Tabs {
  tabs?: {
    tabRenderer?: { content?: { sectionListRenderer?: { contents?: BrowseSection[] } } };
  }[];
}

interface BrowseSection {
  musicCarouselShelfRenderer?: {
    contents?: {
      musicTwoRowItemRenderer?: {
        navigationEndpoint?: { browseEndpoint?: { browseId?: unknown } };
      };
    }[];
  };
  itemSectionRenderer?: { contents?: { lockupViewModel?: Lockup }[] };
}

function sectionsOf(tabs: Tabs | undefined): BrowseSection[] | undefined {
  return tabs?.tabs?.[0]?.tabRenderer?.content?.sectionListRenderer?.contents;
}

interface Lockup {
  contentId?: unknown;
  contentType?: unknown;
  contentImage?: {
    thumbnailViewModel?: {
      overlays?: {
        thumbnailBottomOverlayViewModel?: {
          badges?: { thumbnailBadgeViewModel?: { text?: unknown } }[];
        };
      }[];
    };
  };
  metadata?: {
    lockupMetadataViewModel?: {
      title?: { content?: unknown };
      metadata?: {
        contentMetadataViewModel?: {
          metadataRows?: { metadataParts?: { text?: { content?: unknown } }[] }[];
        };
      };
    };
  };
}

function lockupTrack(video: Lockup): PluginTrack {
  const metadata = video.metadata?.lockupMetadataViewModel;
  // 第一列是頻道，第二列是播放數與多久以前。
  const rows = (metadata?.metadata?.contentMetadataViewModel?.metadataRows ?? []).map((row) =>
    (row.metadataParts ?? [])
      .map((part) => part.text?.content)
      .filter((text) => typeof text === 'string'),
  );
  return track({
    id: video.contentId,
    title: metadata?.title?.content,
    author: rows[0]?.[0],
    duration: (video.contentImage?.thumbnailViewModel?.overlays ?? [])
      .flatMap((o) => o.thumbnailBottomOverlayViewModel?.badges ?? [])
      .map((b) => b.thumbnailBadgeViewModel?.text)
      .filter((text) => typeof text === 'string')
      .find((text) => parseDuration(text) !== undefined),
    views: rows.slice(1).flat().find((text) => parseViews(text) !== undefined),
  });
}

/** 呼叫一次 InnerTube。不帶 cookie、不帶 visitorData，失敗不重送。 */
async function innerTube(
  client: InnerTubeClient,
  endpoint: 'search' | 'player' | 'next' | 'browse',
  request: Record<string, unknown>,
): Promise<unknown> {
  const res = await host.http.request({
    url: `https://${client.host}/youtubei/v1/${endpoint}?prettyPrint=false`,
    method: 'POST',
    headers: {
      'Content-Type': 'application/json',
      'User-Agent': client.userAgent,
      'X-YouTube-Client-Name': `${client.id}`,
      'X-YouTube-Client-Version': client.context.clientVersion,
    },
    body: JSON.stringify({
      // 固定用英文：播放數、日期與不能播的原因都是照英文讀的。
      context: { client: { hl: 'en', userAgent: client.userAgent, ...client.context } },
      ...request,
    }),
  });
  if (res.status !== 200) {
    throw new PluginError(httpError(res.status, endpoint), `${endpoint}: HTTP ${res.status}`);
  }
  try {
    return JSON.parse(res.body);
  } catch {
    throw new PluginError('parse_failure', `${endpoint}: not JSON`);
  }
}

function httpError(status: number, endpoint: string): PluginErrorCode {
  if (status >= 500) return 'network';
  // 解析被拒絕，不論限流還是不收這個 client 了，換一首也一樣。
  if (endpoint === 'player' || status === 403) return 'source_blocked';
  return status === 429 ? 'rate_limited' : 'parse_failure';
}

function videoId(trackId: string): string {
  if (!VIDEO_ID.test(trackId)) {
    throw new PluginError('not_found', `not a YouTube video id: ${trackId}`);
  }
  return trackId;
}

/** 放進 [map] 的最後，超過 [limit] 個就丟掉最舊的。 */
function remember<V>(map: Map<string, V>, key: string, value: V, limit: number): void {
  map.delete(key);
  map.set(key, value);
  if (map.size > limit) map.delete(map.keys().next().value as string);
}

/** `m:ss` 或 `h:mm:ss`；認不得時不給時長。 */
function parseDuration(text: string | undefined): number | undefined {
  if (text === undefined || !/^\d+(:\d{2}){1,2}$/.test(text)) return undefined;
  const seconds = text.split(':').reduce((total, part) => total * 60 + Number(part), 0);
  return seconds > 0 ? seconds * 1000 : undefined;
}

const UNITS: Record<string, number> = { K: 1e3, M: 1e6, B: 1e9 };

/** `1,851,073,789 views`、`5.2M views`、`No views`；其他的不算播放數。 */
function parseViews(text: string | undefined): number | undefined {
  if (text === undefined) return undefined;
  if (/^no views$/i.test(text)) return 0;
  const match = /^([\d,]+(?:\.\d+)?)([KMB]?) views?$/i.exec(text);
  if (match === null) return undefined;
  const unit = UNITS[(match[2] as string).toUpperCase()] ?? 1;
  return Math.round(Number((match[1] as string).replaceAll(',', '')) * unit);
}

const MONTHS = 'Jan Feb Mar Apr May Jun Jul Aug Sep Oct Nov Dec'.split(' ');

/**
 * `Oct 24, 2009`，前面可能有 `Premiered`、`Streamed live on`。只有日期，取 UTC
 * 中午：畫面換成當地時間後，多數時區還是同一天。
 */
function parseDate(text: string | undefined): number | undefined {
  const match = /\b([A-Z][a-z]{2}) (\d{1,2}), (\d{4})$/.exec(text ?? '');
  const month = match === null ? -1 : MONTHS.indexOf(match[1] as string);
  return match === null || month < 0
    ? undefined
    : Date.UTC(Number(match[3]), month, Number(match[2]), 12);
}

/** 只有數字的字串；其他都當成沒給。 */
function digits(text: unknown): number | undefined {
  return typeof text === 'string' && /^\d+$/.test(text) ? Number(text) : undefined;
}
