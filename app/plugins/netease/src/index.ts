// 網易雲音樂插件，全程匿名。插件能力：search、resolveStream、trackInfo、
// charts、recommendedPlaylists、readPlaylist。
//
// 曲目 id 是網易雲的歌曲 id（十進位數字）。搜尋、榜與曲目詳情走明文的 `/api/`，
// 播放網址走加密的 `/eapi/`（eapi.ts）。
import { eapiForm } from './eapi';

const API = 'https://music.163.com';
const SEARCH_PATH = '/api/cloudsearch/pc';
const DETAIL_PATH = '/api/v3/song/detail';
const PLAYLIST_PATH = '/api/v6/playlist/detail';
const RECOMMENDED_PATH = '/api/personalized/playlist';

const STREAM_HOST = 'https://interface3.music.163.com';
const STREAM_PATH = '/song/enhance/player/url/v1';

/** 官方的榜是公開的歌單：manifest 的榜 id 對歌單 id。 */
const CHARTS = new Map([
  ['hot', 3778678],
  ['rising', 19723756],
  ['new', 3779629],
]);

/** `type=1` 是單曲。 */
const SEARCH_TYPE_SONG = 1;
const PAGE_SIZE = 20;

/** 320 kbps；匿名拿不到這麼高時，音源自己給低一級的。 */
const LEVEL = 'exhigh';

const REFERER = 'https://music.163.com/';
const USER_AGENT =
  'Mozilla/5.0 (Windows NT 10.0; WOW64) AppleWebKit/537.36 ' +
  '(KHTML, like Gecko) Safari/537.36 Chrome/91.0.4472.164 ' +
  'NeteaseMusicDesktop/3.0.18.203152';

const TRACK_ID = /^[1-9]\d{0,15}$/;

export async function search({ query, page = 1 }: SearchRequest): Promise<SearchResponse> {
  const body = await post(API + SEARCH_PATH, form({
    s: query,
    type: SEARCH_TYPE_SONG,
    limit: PAGE_SIZE,
    offset: (page - 1) * PAGE_SIZE,
    total: true,
  }));
  const result = record(body.result);
  const songs = list(result.songs);
  // 讀不到總數時當成最後一頁，不會一直載入。
  const total = count(result.songCount) ?? 0;
  return {
    tracks: songs.map(toTrack),
    isEnd: songs.length === 0 || page * PAGE_SIZE >= total,
  };
}

export async function charts({ chartId, limit }: ChartsRequest): Promise<ChartsResponse> {
  const id = CHARTS.get(chartId);
  if (id === undefined) throw new PluginError('not_found', `no such chart: ${chartId}`);
  // `n` 是附上完整資料的歌數，不用再查一次曲目詳情；`s` 是收藏者數，不要。
  const body = await post(API + PLAYLIST_PATH, form({ id, n: limit, s: 0 }));
  const playable = bitrates(body);
  const songs = list(record(body.playlist).tracks).slice(0, limit);
  return {
    tracks: songs.map((song) => {
      const { id: songId, fee } = record(song);
      return { ...toTrack(song), access: accessOf(fee, playable.get(songId)) };
    }),
  };
}

export async function recommendedPlaylists({
  limit,
}: RecommendedPlaylistsRequest): Promise<RecommendedPlaylistsResponse> {
  const body = await post(API + RECOMMENDED_PATH, form({ limit }));
  const items = list(body.result);
  const playlists = items.flatMap((item) => {
    const playlist = toPlaylist(record(item), record(item).picUrl);
    return playlist === undefined ? [] : [playlist];
  });
  if (playlists.length === 0) {
    throw new PluginError('parse_failure', `none of ${items.length} playlists can be read`);
  }
  return { playlists };
}

/** 一頁問幾首的資料；一次 500 首也收，回應約 1 MB（事實 F45）。 */
const PLAYLIST_PAGE_SIZE = 200;

/** 最近幾張歌單的全部編號，翻頁時不用再問一次。 */
const playlistSongs = new Map<string, unknown[]>();
const KEPT_PLAYLISTS = 4;

export async function readPlaylist({
  playlistId,
  pageToken,
}: ReadPlaylistRequest): Promise<ReadPlaylistResponse> {
  if (!TRACK_ID.test(playlistId)) {
    throw new PluginError('not_found', 'not a netease playlist id');
  }
  // 權杖是下一首的位置。
  if (pageToken !== undefined && !/^[1-9]\d{0,6}$/.test(pageToken)) {
    throw new PluginError('parse_failure', 'not a page token of this plugin');
  }
  const start = Number(pageToken ?? 0);
  let playlist: PluginPlaylist | undefined;
  let songs = pageToken === undefined ? undefined : playlistSongs.get(playlistId);
  if (songs === undefined) {
    const read = await playlistDetail(playlistId);
    songs = read.songs;
    if (pageToken === undefined) playlist = read.playlist;
  }
  playlistSongs.delete(playlistId);
  playlistSongs.set(playlistId, songs);
  if (playlistSongs.size > KEPT_PLAYLISTS) {
    playlistSongs.delete(playlistSongs.keys().next().value as string);
  }

  const end = start + PLAYLIST_PAGE_SIZE;
  const asked = songs.slice(start, end);
  const tracks = await songsById(asked);
  return {
    playlist,
    tracks,
    unavailableCount: asked.length - tracks.length,
    nextPageToken: end < songs.length ? String(end) : undefined,
  };
}

/** 歌單的外觀與全部編號。曲目的資料這裡只給前 10 首，不用它（事實 F45）。 */
async function playlistDetail(
  id: string,
): Promise<{ playlist: PluginPlaylist; songs: unknown[] }> {
  const body = await post(API + PLAYLIST_PATH, form({ id, n: 0, s: 0 }), {
    404: 'not_found',
  });
  const detail = record(body.playlist);
  const playlist = toPlaylist(detail, detail.coverImgUrl);
  if (playlist === undefined || !Array.isArray(detail.trackIds)) {
    throw new PluginError('parse_failure', 'a playlist without a name or its song ids');
  }
  return { playlist, songs: detail.trackIds.map((song) => record(song).id) };
}

/** 照 [ids] 的順序；下架的歌不在回應裡（事實 F45），讀不懂的也略過。 */
async function songsById(ids: unknown[]): Promise<PluginTrack[]> {
  const known = ids.filter((id) => count(id));
  if (known.length === 0) return [];
  let body: Fields;
  try {
    const c = JSON.stringify(known.map((id) => ({ id })));
    body = await post(API + DETAIL_PATH, form({ c }), { 404: 'not_found' });
  } catch (e) {
    // 問的全部下架時整次回 404。
    if (e instanceof PluginError && e.code === 'not_found') return [];
    throw e;
  }
  const songs = list(body.songs);
  const playable = bitrates(body);
  const byId = new Map<unknown, PluginTrack>();
  for (const song of songs) {
    try {
      const { id, fee } = record(song);
      byId.set(id, { ...toTrack(song), access: accessOf(fee, playable.get(id)) });
    } catch {
      // 一首壞的不拖累整頁，算在 unavailableCount。
    }
  }
  if (songs.length > 0 && byId.size === 0) {
    throw new PluginError('parse_failure', `none of ${songs.length} songs can be read`);
  }
  return ids.flatMap((id) => byId.get(id) ?? []);
}

/** 每首歌現在播得了的位元率（[accessOf]）；歌單詳情與曲目詳情的回應都有。 */
function bitrates(body: Fields): Map<unknown, number | undefined> {
  return new Map(
    list(body.privileges).map((item) => [record(item).id, count(record(item).pl)]),
  );
}

/** 推薦與讀歌單的形狀一樣，只有封面的欄位名不同。沒有 id 或名稱時是 undefined。 */
function toPlaylist(item: Fields, picture: unknown): PluginPlaylist | undefined {
  const id = count(item.id);
  const title = text(item.name);
  if (!id || title === undefined) return undefined;
  return {
    id: String(id),
    title,
    author: text(record(item.creator).nickname),
    description: text(item.description),
    coverUrl: coverUrl(picture, 320),
    coverLargeUrl: coverUrl(picture, 720),
    trackCount: count(item.trackCount),
    playCount: count(item.playCount),
    url: `https://music.163.com/playlist?id=${id}`,
  };
}

export async function trackInfo({ trackId }: TrackInfoRequest): Promise<TrackInfoResponse> {
  const { song } = await songDetail(checkedId(trackId));
  // 不知道發佈時間時是 0。播放數與簡介網易雲沒有給。
  const publishedAtMs = count(song.publishTime);
  return {
    album: text(record(song.al).name),
    publishedAtMs: publishedAtMs === 0 ? undefined : publishedAtMs,
  };
}

export async function resolveStream({
  trackId,
}: ResolveStreamRequest): Promise<ResolveStreamResponse> {
  const id = checkedId(trackId);
  const body = await post(
    `${STREAM_HOST}/eapi${STREAM_PATH}`,
    eapiForm(`/api${STREAM_PATH}`, { ids: [id], level: LEVEL, encodeType: 'flac' }),
  );
  const stream = record(list(body.data)[0]);
  const url = text(stream.url);
  if (url === undefined) throw await whyUnplayable(id, stream);
  // 給的是片段的網址，看起來和整首的一樣，不能當成整首。
  if (stream.freeTrialInfo != null) {
    throw new PluginError('unavailable_trial_only', 'only a trial clip');
  }
  const expiresIn = count(stream.expi);
  const bitrate = count(stream.br);
  return {
    // 回的是 http，同一個網址用 https 也收；宿主只收 https（決定 0165）。
    url: url.replace(/^http:/, 'https:'),
    headers: { Referer: REFERER, 'User-Agent': USER_AGENT },
    expiresAtMs: expiresIn ? Date.now() + expiresIn * 1000 : undefined,
    codec: codecOf(stream.type),
    bitrate: bitrate || undefined,
  };
}

/** 曲目詳情的 `fee`：要付什麼錢才能聽。其他值（0、8）不用付錢。 */
const FEE_MEMBERSHIP = 1;
const FEE_ALBUM = 4;

/**
 * [bitrate] 是曲目詳情或歌單詳情的 `privileges.pl`：現在的身分播得了的位元率，0 是播不了（證據
 * 087 的 facts-draft）。播不了的，`fee` 只說得出要付錢的（事實 F15）；其他的分不出是要
 * 登入還是沒有播放權（事實 F16）。沒給 `pl` 時只看 `fee`。
 */
function accessOf(fee: unknown, bitrate: number | undefined): PluginTrack['access'] {
  if (bitrate) return undefined;
  if (fee === FEE_MEMBERSHIP) return 'membership';
  if (fee === FEE_ALBUM) return 'purchase';
  return bitrate === 0 ? 'unavailable' : undefined;
}

/** 串流回應的 `flag` 有這個位元：沒有播放權，沒說是版權還是地區。 */
const FLAG_NO_RIGHTS = 256;

/** 免費的歌沒登入拿不到時，串流回應的 `code`（事實 F16）。 */
const NEEDS_LOGIN = new Set<unknown>([301, 403, 404]);

/**
 * 沒給網址的原因。匿名時串流回應幾乎都長一樣（`code` 404、`fee` 0，會員歌也是），
 * 要再查一次曲目詳情，那裡的 `fee` 才是準的。
 */
async function whyUnplayable(id: number, stream: Fields): Promise<PluginError> {
  const { song, privilege } = await songDetail(id);
  const detail =
    `no url: code ${String(stream.code)}, flag ${String(stream.flag)}, ` +
    `fee ${String(song.fee)}`;
  if (privilege.toast === true) return new PluginError('unavailable_region', detail);
  if (song.fee === FEE_MEMBERSHIP) {
    return new PluginError('unavailable_membership_required', detail);
  }
  // 要買專輯，有會員也不行；提示寫的是「要付費才能聽完整版」。
  if (song.fee === FEE_ALBUM) return new PluginError('unavailable_trial_only', detail);
  if (
    ((count(stream.flag) ?? 0) & FLAG_NO_RIGHTS) !== 0 ||
    !NEEDS_LOGIN.has(stream.code)
  ) {
    return new PluginError('unavailable', detail);
  }
  return new PluginError('login_required', detail);
}

type Fields = Record<string, unknown>;

async function songDetail(id: number): Promise<{ song: Fields; privilege: Fields }> {
  const body = await post(API + DETAIL_PATH, form({ c: JSON.stringify([{ id }]) }));
  const song = list(body.songs)[0];
  if (song === undefined) throw new PluginError('not_found', `no song ${id}`);
  return { song: record(song), privilege: record(list(body.privileges)[0]) };
}

/** 搜尋、榜與曲目詳情的歌是同一種形狀。 */
function toTrack(item: unknown): PluginTrack {
  const song = record(item);
  const id = count(song.id);
  const title = text(song.name);
  if (!id || title === undefined) {
    throw new PluginError('parse_failure', 'a song without id or name');
  }
  const picture = record(song.al).picUrl;
  return {
    id: String(id),
    title,
    author: list(song.ar)
      .map((artist) => text(record(artist).name))
      .filter((name) => name !== undefined)
      .join(', '),
    durationMs: count(song.dt) || undefined,
    coverUrl: coverUrl(picture, 160),
    coverLargeUrl: coverUrl(picture, 720),
    // 不用網站自己的 `/#/song?id=`：宿主不收帶 `#` 的網址，這個開到同一頁。
    url: `https://music.163.com/song?id=${id}`,
  };
}

/** 封面原圖改成 https，加圖床的縮圖參數：邊長 [size] 的正方形。 */
function coverUrl(picture: unknown, size: number): string | undefined {
  const match = typeof picture === 'string' ? /^https?:\/\/([^?#]+)/.exec(picture) : null;
  return match ? `https://${match[1]}?param=${size}y${size}` : undefined;
}

function codecOf(type: unknown): string | undefined {
  switch (typeof type === 'string' ? type.toLowerCase() : undefined) {
    case 'mp3':
      return 'mp3';
    case 'm4a':
    case 'aac':
      return 'mp4a.40.2';
    case 'flac':
      return 'flac';
    default:
      return undefined;
  }
}

function checkedId(trackId: string): number {
  if (!TRACK_ID.test(trackId)) {
    throw new PluginError('not_found', `not a netease track id: ${trackId}`);
  }
  return Number(trackId);
}

/** 操作太頻繁；HTTP 狀態碼與內文的 `code` 都可能是它（內文的帶負號）。 */
const RATE_LIMITED = new Set([429, 460, 462]);

/** [meanings]：這個端點自己的 `code` 是什麼錯。 */
async function post(
  url: string,
  body: string,
  meanings: Partial<Record<number, PluginErrorCode>> = {},
): Promise<Fields> {
  const res = await host.http.request({
    url,
    method: 'POST',
    headers: {
      'User-Agent': USER_AGENT,
      Referer: REFERER,
      Origin: 'https://music.163.com',
      Accept: 'application/json, text/plain, */*',
      'Content-Type': 'application/x-www-form-urlencoded',
    },
    body,
  });
  if (RATE_LIMITED.has(res.status)) {
    throw new PluginError('rate_limited', `HTTP ${res.status}`);
  }
  if (res.status !== 200) throw new PluginError('network', `HTTP ${res.status}`);
  let json: Fields;
  try {
    json = record(JSON.parse(res.body));
  } catch {
    throw new PluginError('parse_failure', 'response is not JSON');
  }
  const { code } = json;
  if (code === 200) return json;
  const detail = `code ${String(code)}: ${String(json.message ?? json.msg)}`;
  if (typeof code === 'number' && RATE_LIMITED.has(Math.abs(code))) {
    throw new PluginError('rate_limited', detail);
  }
  const meaning = typeof code === 'number' ? meanings[code] : undefined;
  if (meaning !== undefined) throw new PluginError(meaning, detail);
  if (code === 301) throw new PluginError('login_required', detail);
  throw new PluginError('parse_failure', detail);
}

function form(fields: Record<string, string | number | boolean>): string {
  return Object.entries(fields)
    .map(([name, value]) => `${name}=${encodeURIComponent(value)}`)
    .join('&');
}

/** 物件的欄位；不是物件時當成空的。 */
function record(value: unknown): Fields {
  return typeof value === 'object' && value !== null ? (value as Fields) : {};
}

function list(value: unknown): unknown[] {
  return Array.isArray(value) ? value : [];
}

/** 有內容的文字，其他都當成沒給。 */
function text(value: unknown): string | undefined {
  return typeof value === 'string' && value.trim() !== '' ? value : undefined;
}

/** 非負整數，其他都當成沒給。 */
function count(value: unknown): number | undefined {
  return Number.isSafeInteger(value) && (value as number) >= 0 ? (value as number) : undefined;
}
