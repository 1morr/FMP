// YouTube 插件：自己呼叫 InnerTube（決定 0161），全程匿名。插件能力：search、
// resolveStream、trackInfo、charts、recommendedPlaylists、readPlaylist。實測的依據在 docs/evidence/079、080。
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

/** YouTube 官方 Music 頻道整理的本週熱門影片，公開播放清單（事實 F48）。 */
const NEW_THIS_WEEK = 'OLPPnm121Qlcoo7kKykmswKG0IepmDUVpag';

export async function charts({ chartId, limit }: ChartsRequest): Promise<ChartsResponse> {
  const list = (await innerTube(WEB, 'browse', {
    browseId: chartId === 'new-this-week' ? `VL${NEW_THIS_WEEK}` : await videoChart(),
  })) as PlaylistPage;
  return { tracks: tracksOf(playlistVideos(list).videos, lockupTrack).slice(0, limit) };
}

/**
 * YouTube Music 的榜頁連到公開的播放清單，依網路位置決定是哪個地區的；打開第一張
 * 有 100 首。
 */
async function videoChart(): Promise<string> {
  const page = (await innerTube(WEB_REMIX, 'browse', {
    browseId: 'FEmusic_charts',
  })) as ChartsPage;
  if (notOffered(page)) {
    throw new PluginError('unavailable_region', 'YouTube Music is not offered here');
  }
  const browseId = (sectionsOf(page.contents?.singleColumnBrowseResultsRenderer) ?? [])
    .flatMap((s) => s?.musicCarouselShelfRenderer?.contents ?? [])
    .map((c) => c?.musicTwoRowItemRenderer?.navigationEndpoint?.browseEndpoint?.browseId)
    .find((id) => typeof id === 'string' && id.startsWith('VLPL'));
  if (browseId === undefined) {
    throw new PluginError('parse_failure', 'the charts page links to no playlist');
  }
  return browseId as string;
}

/**
 * YouTube Music 不提供服務的地方，每一頁都只有一句「YouTube Music isn't available in
 * your country」（事實 F48）。
 */
function notOffered(page: ChartsPage): boolean {
  return (sectionsOf(page.contents?.singleColumnBrowseResultsRenderer) ?? [])
    .flatMap((s) => s?.itemSectionRenderer?.contents ?? [])
    .some(
      (item) =>
        item?.messageRenderer?.icon?.iconType === 'MUSIC_UNAVAILABLE' ||
        /\bavailable in your (country|region)\b/i.test(
          textOf(item?.messageRenderer?.text) ?? '',
        ),
    );
}

/**
 * YouTube Music 首頁的公開播放清單；有哪些依網路位置與每次請求變（事實 F42）。它不
 * 提供服務的地方，用官方 Music 頻道列的那些。
 */
export async function recommendedPlaylists({
  limit,
}: RecommendedPlaylistsRequest): Promise<RecommendedPlaylistsResponse> {
  const page = (await innerTube(WEB_REMIX, 'browse', {
    browseId: 'FEmusic_home',
  })) as ChartsPage;
  if (notOffered(page)) return { playlists: (await channelPlaylists()).slice(0, limit) };
  const sections = sectionsOf(page.contents?.singleColumnBrowseResultsRenderer);
  if (!Array.isArray(sections)) {
    throw new PluginError('parse_failure', 'the home page has no sections');
  }
  const playlists = sections
    .flatMap((s) => s?.musicCarouselShelfRenderer?.contents ?? [])
    .flatMap((c) => homePlaylist(c?.musicTwoRowItemRenderer) ?? []);
  if (playlists.length === 0) {
    throw new PluginError(
      'parse_failure',
      `no playlists in the ${sections.length} sections of the home page`,
    );
  }
  return { playlists: playlists.slice(0, limit) };
}

/** YouTube 官方編的歌單。其他 `RD` 開頭的是電台，不收。 */
const OFFICIAL = 'RDCLAK';

/** YouTube 官方的 Music 頻道，一般的 YouTube 頁面（事實 F48）。 */
const MUSIC_CHANNEL = 'UC-9-kyTW8ZkZNDHQJ6FgpwQ';

/** 頻道頁上的官方歌單，照頁面的順序；有的在兩排都出現，只留第一次。 */
async function channelPlaylists(): Promise<PluginPlaylist[]> {
  const page = (await innerTube(WEB, 'browse', { browseId: MUSIC_CHANNEL })) as ChannelPage;
  const playlists = new Map<string, PluginPlaylist>();
  const rows =
    page.contents?.twoColumnBrowseResultsRenderer?.tabs?.[0]?.tabRenderer?.content
      ?.richGridRenderer?.contents ?? [];
  for (const item of rows.flatMap(
    (row) => row?.richSectionRenderer?.content?.richShelfRenderer?.contents ?? [],
  )) {
    const lockup = item?.richItemRenderer?.content?.lockupViewModel;
    const id = lockup?.contentId;
    const title = lockup?.metadata?.lockupMetadataViewModel?.title?.content;
    if (
      typeof id !== 'string' ||
      !id.startsWith(OFFICIAL) ||
      !PLAYLIST_ID.test(id) ||
      typeof title !== 'string' ||
      title.trim() === '' ||
      playlists.has(id)
    ) {
      continue;
    }
    // 由小到大 180、640、1200；大封面用 640 的就夠。網址少了參數就打不開。
    const sources =
      lockup?.contentImage?.collectionThumbnailViewModel?.primaryThumbnail?.thumbnailViewModel
        ?.image?.sources ?? [];
    // 這一張壞了只少它，不拖累其他的。
    if (!Array.isArray(sources)) continue;
    const covers = sources
      .map((s) => s?.url)
      .filter((url) => typeof url === 'string')
      .filter((url) => /^https?:\/\/[^/]/.test(url));
    // 標示的首數不給：和打開後的不一樣（事實 F48）。
    playlists.set(id, {
      id,
      title: title.trim(),
      author: 'YouTube Music',
      coverUrl: covers[0],
      coverLargeUrl: covers[1] ?? covers[0],
      url: playlistUrl(id),
    });
  }
  if (playlists.size === 0) {
    throw new PluginError('parse_failure', 'no official playlists on the music channel');
  }
  return [...playlists.values()];
}

/** 專輯、電台與讀不懂的是 undefined：一張壞的不拖累其他的。 */
function homePlaylist(item: TwoRowItem | undefined): PluginPlaylist | undefined {
  const browseId = item?.navigationEndpoint?.browseEndpoint?.browseId;
  const title = textOf(item?.title)?.trim();
  if (typeof browseId !== 'string' || !/^VL(PL|RDCLAK)/.test(browseId) || !title) {
    return undefined;
  }
  const id = browseId.slice(2);
  if (!PLAYLIST_ID.test(id)) return undefined;
  const official = id.startsWith(OFFICIAL);
  // 使用者的是「<建立者> • 558K views」，官方的是裡面有誰的歌。首數這裡沒有。
  const subtitle = textOf(item?.subtitle) ?? '';
  const parts = official ? [] : subtitle.split(' • ');
  const covers = (
    item?.thumbnailRenderer?.musicThumbnailRenderer?.thumbnail?.thumbnails ?? []
  )
    .map((t) => t?.url)
    .filter((url) => typeof url === 'string')
    .filter((url) => /^https?:\/\/[^/]/.test(url));
  return {
    id,
    title,
    author: official
      ? 'YouTube Music'
      : parts.find((part) => part !== '' && parseViews(part) === undefined),
    description: official ? subtitle : undefined,
    coverUrl: covers[0],
    coverLargeUrl: covers.at(-1),
    playCount: parts.map(parseViews).find((views) => views !== undefined),
    url: playlistUrl(id),
  };
}

function playlistUrl(id: string): string {
  return `https://www.youtube.com/playlist?list=${id}`;
}

const PLAYLIST_ID = /^[\w-]{2,64}$/;

/**
 * 權杖是「<已經算過幾首>/<標示幾首>/<讀過的影片 id>/<YouTube 的權杖>」。沒滿一頁的
 * 清單也給下一頁，打開是推薦的架子（事實 F43）：數夠了就不問。
 *
 * 讀過的 id 只有官方歌單帶：它的下一頁會重複前面的（事實 F43）。使用者的清單可能真的
 * 放兩次同一支，不能去掉。
 */
const PAGE_TOKEN = /^(\d+)\/(\d*)\/([\w-]*)\/(.+)$/s;

/** 權杖最長 16384 個字元，一個 id 11 個；官方歌單看過的是一兩百首。 */
const KEPT_IDS = 1200;

export async function readPlaylist({
  playlistId,
  pageToken,
}: ReadPlaylistRequest): Promise<ReadPlaylistResponse> {
  if (!PLAYLIST_ID.test(playlistId)) {
    throw new PluginError('not_found', 'not a YouTube playlist id');
  }
  const token = pageToken === undefined ? undefined : PAGE_TOKEN.exec(pageToken);
  if (token === null) {
    throw new PluginError('parse_failure', 'not a page token of this plugin');
  }
  const page = (await innerTube(
    WEB,
    'browse',
    token ? { continuation: token[4] } : { browseId: `VL${playlistId}` },
  )) as PlaylistPage;
  const { videos: given, next } = playlistVideos(page);
  if (next !== undefined && next === token?.[4]) {
    throw new PluginError('parse_failure', 'the next page is this page again');
  }
  const official = playlistId.startsWith(OFFICIAL);
  const read: string[] = token?.[3]?.match(/.{11}/g) ?? [];
  const videos = official ? given.filter((v) => !read.includes(v.contentId as string)) : given;
  const tracks = tracksOf(videos, lockupTrack);
  const unavailableCount = videos.length - tracks.length + hiddenVideos(page);
  const playlist = token
    ? undefined
    : playlistHeader(page, playlistId, videos.map((v) => v.contentId)[0]);
  const total = token ? (token[2] ? Number(token[2]) : undefined) : playlist?.trackCount;
  const counted = Number(token?.[1] ?? 0) + tracks.length + unavailableCount;
  const more = next !== undefined && videos.length > 0 && counted < (total ?? Infinity);
  // 讀不懂的也記，下一頁重複時才不會再算一次。
  const seen = videos.map((v) => v.contentId).filter((id) => VIDEO_ID.test(`${id}`));
  const ids = official ? [...read, ...seen].slice(-KEPT_IDS).join('') : '';
  return {
    playlist,
    tracks,
    unavailableCount,
    nextPageToken: more ? `${counted}/${total ?? ''}/${ids}/${next}` : undefined,
  };
}

interface PlaylistPage {
  contents?: { twoColumnBrowseResultsRenderer?: Tabs };
  onResponseReceivedActions?: {
    appendContinuationItemsAction?: { continuationItems?: BrowseSection[] };
  }[];
  header?: {
    /** 官方歌單的標頭。 */
    playlistHeaderRenderer?: {
      title?: Text;
      ownerText?: Text;
      descriptionText?: Text;
      numVideosText?: Text;
    };
    pageHeaderRenderer?: {
      content?: {
        pageHeaderViewModel?: {
          title?: { dynamicTextViewModel?: { text?: { content?: unknown } } };
          description?: {
            descriptionPreviewViewModel?: { description?: { content?: unknown } };
          };
          metadata?: {
            contentMetadataViewModel?: {
              metadataRows?: {
                metadataParts?: {
                  text?: { content?: unknown };
                  avatarStack?: {
                    avatarStackViewModel?: { text?: { content?: unknown } };
                  };
                }[];
              }[];
            };
          };
        };
      };
    };
  };
  alerts?: {
    alertRenderer?: { type?: unknown; text?: Text };
    alertWithButtonRenderer?: { text?: Text };
  }[];
}

/**
 * 第一頁的影片包在區塊裡，之後的頁直接放。權杖滿一頁時和影片同一層，沒滿時在區塊
 * 外面（事實 F43）。
 */
function playlistVideos(page: PlaylistPage): { videos: Lockup[]; next?: string } {
  const sections = [
    ...(sectionsOf(page.contents?.twoColumnBrowseResultsRenderer) ?? []),
    ...(page.onResponseReceivedActions ?? []).flatMap(
      (a) => a?.appendContinuationItemsAction?.continuationItems ?? [],
    ),
  ];
  const items = sections.flatMap((s) => [s, ...(s?.itemSectionRenderer?.contents ?? [])]);
  const next = items
    .map(
      (s) =>
        s?.continuationItemViewModel?.continuationCommand?.innertubeCommand
          ?.continuationCommand?.token,
    )
    .find((t) => typeof t === 'string');
  return {
    videos: items
      .flatMap((c) => (c?.lockupViewModel ? [c.lockupViewModel] : []))
      .filter((v) => v.contentType === 'LOCKUP_CONTENT_TYPE_VIDEO'),
    next: next as string | undefined,
  };
}

/** 「7 unavailable videos are hidden」；標示的首數把它們算在內。 */
function hiddenVideos(page: PlaylistPage): number {
  for (const alert of page.alerts ?? []) {
    const match = /^([\d,]+) unavailable videos? /.exec(
      textOf(alert?.alertWithButtonRenderer?.text) ?? '',
    );
    if (match) return Number((match[1] as string).replaceAll(',', ''));
  }
  return 0;
}

function playlistHeader(
  page: PlaylistPage,
  id: string,
  firstVideo: unknown,
): PluginPlaylist {
  const header = page.header?.pageHeaderRenderer?.content?.pageHeaderViewModel;
  const official = page.header?.playlistHeaderRenderer;
  const title = header?.title?.dynamicTextViewModel?.text?.content ?? textOf(official?.title);
  if (typeof title !== 'string' || title === '') {
    // 不存在與私人的都沒有標頭，只有一句錯誤。
    const error = (page.alerts ?? []).some((a) => a?.alertRenderer?.type === 'ERROR');
    throw new PluginError(
      error ? 'not_found' : 'parse_failure',
      'a playlist page without a title',
    );
  }
  const parts = (header?.metadata?.contentMetadataViewModel?.metadataRows ?? [])
    .flatMap((row) => row?.metadataParts ?? [])
    .map((part) => part?.avatarStack?.avatarStackViewModel?.text?.content ?? part?.text?.content)
    .filter((text) => typeof text === 'string');
  const description =
    header?.description?.descriptionPreviewViewModel?.description?.content ??
    textOf(official?.descriptionText);
  const cover = typeof firstVideo === 'string' && VIDEO_ID.test(firstVideo);
  return {
    id,
    title,
    author:
      parts.find((part) => part.startsWith('by '))?.slice(3) ?? textOf(official?.ownerText),
    description: typeof description === 'string' ? description : undefined,
    // YouTube 自己也是拿第一支影片當封面；回應裡的網址帶簽名，不用。
    coverUrl: cover ? `https://i.ytimg.com/vi/${firstVideo}/mqdefault.jpg` : undefined,
    coverLargeUrl: cover ? `https://i.ytimg.com/vi/${firstVideo}/hq720.jpg` : undefined,
    trackCount: [...parts, textOf(official?.numVideosText) ?? '']
      .map(parseVideoCount)
      .find((n) => n !== undefined),
    // 官方歌單一律寫「No views」，不給。
    playCount: parts.map(parseViews).find((n) => n !== undefined),
    url: playlistUrl(id),
  };
}

/** `182 videos`、`No videos`；其他的不算。 */
function parseVideoCount(text: string): number | undefined {
  if (/^no videos$/i.test(text)) return 0;
  const match = /^([\d,]+) videos?$/i.exec(text);
  return match ? Number((match[1] as string).replaceAll(',', '')) : undefined;
}

interface ChartsPage {
  contents?: { singleColumnBrowseResultsRenderer?: Tabs };
}

interface ChannelPage {
  contents?: {
    twoColumnBrowseResultsRenderer?: {
      tabs?: {
        tabRenderer?: { content?: { richGridRenderer?: { contents?: ChannelRow[] } } };
      }[];
    };
  };
}

interface ChannelRow {
  richSectionRenderer?: {
    content?: {
      richShelfRenderer?: {
        contents?: { richItemRenderer?: { content?: { lockupViewModel?: Lockup } } }[];
      };
    };
  };
}

interface Tabs {
  tabs?: {
    tabRenderer?: { content?: { sectionListRenderer?: { contents?: BrowseSection[] } } };
  }[];
}

interface BrowseSection extends PlaylistItem {
  musicCarouselShelfRenderer?: {
    contents?: { musicTwoRowItemRenderer?: TwoRowItem }[];
  };
  itemSectionRenderer?: { contents?: PlaylistItem[] };
}

interface PlaylistItem {
  messageRenderer?: { text?: Text; icon?: { iconType?: unknown } };
  lockupViewModel?: Lockup;
  continuationItemViewModel?: {
    continuationCommand?: {
      innertubeCommand?: { continuationCommand?: { token?: unknown } };
    };
  };
}

interface TwoRowItem {
  title?: Text;
  subtitle?: Text;
  thumbnailRenderer?: {
    musicThumbnailRenderer?: { thumbnail?: { thumbnails?: { url?: unknown }[] } };
  };
  navigationEndpoint?: { browseEndpoint?: { browseId?: unknown } };
}

function sectionsOf(tabs: Tabs | undefined): BrowseSection[] | undefined {
  return tabs?.tabs?.[0]?.tabRenderer?.content?.sectionListRenderer?.contents;
}

interface Lockup {
  contentId?: unknown;
  contentType?: unknown;
  contentImage?: {
    /** 歌單的；影片的直接是 thumbnailViewModel。 */
    collectionThumbnailViewModel?: {
      primaryThumbnail?: { thumbnailViewModel?: { image?: { sources?: { url?: unknown }[] } } };
    };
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
