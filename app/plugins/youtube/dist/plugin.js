// youtube/src/clients.ts
var IOS_PRODUCER = {
  host: "www.youtube.com",
  id: 92,
  userAgent: "com.google.ios.youtubeproducer/0.147.945 (iPhone16,2; U; CPU iOS 18_3_2 like Mac OS X;)",
  context: {
    clientName: "IOS_PRODUCER",
    clientVersion: "0.147.945",
    deviceMake: "Apple",
    deviceModel: "iPhone16,2",
    osName: "iPhone",
    osVersion: "18.3.2.22D82"
  }
};
var WEB = {
  host: "www.youtube.com",
  id: 1,
  userAgent: "Mozilla/5.0",
  context: { clientName: "WEB", clientVersion: "2.20260708.00.00" }
};
var WEB_REMIX = {
  host: "music.youtube.com",
  id: 67,
  userAgent: "Mozilla/5.0",
  context: { clientName: "WEB_REMIX", clientVersion: "1.20260707.12.00" }
};

// youtube/src/playability.ts
function textOf(text) {
  if (typeof text?.simpleText === "string") return text.simpleText;
  if (!Array.isArray(text?.runs)) return void 0;
  return text.runs.map((r) => typeof r?.text === "string" ? r.text : "").join("");
}
var REASONS = [
  [/\bbot\b|captcha|unusual traffic/, "source_blocked"],
  // 整個 session 被限流（yt-dlp `_video.py`），換一首也一樣。單獨的「稍後再試」不算。
  [/\bcontent\b.*\bavailable\b.*try again later/, "source_blocked"],
  [/\bprivate\b/, "unavailable_private"],
  [/\bcopyright\b/, "unavailable_copyright"],
  [/\b(country|countries|region|location)\b/, "unavailable_region"],
  [/\bmembers?(hip)?\b/, "unavailable_membership_required"],
  [/\bage\b|age-restricted|inappropriate/, "login_required"],
  [/\blive\b|\bpremieres?\b/, "unavailable_live"],
  [/\b(removed|deleted|terminated|closed)\b/, "not_found"]
];
function checkPlayable(player) {
  const { status, reason, errorScreen } = player.playabilityStatus ?? {};
  if (typeof status !== "string") {
    throw new PluginError("parse_failure", "player without a playability status");
  }
  const { isLive, isLiveContent, isUpcoming } = player.videoDetails ?? {};
  const live = isLive === true || isUpcoming === true;
  if (status === "OK" && !live) return;
  const said = [
    typeof reason === "string" ? reason : "",
    textOf(errorScreen?.playerErrorMessageRenderer?.subreason) ?? ""
  ].join(" ");
  const code = () => {
    if (errorScreen?.playerCaptchaViewModel !== void 0) return "source_blocked";
    const known = REASONS.find(([words]) => words.test(said.toLowerCase()));
    if (known !== void 0) return known[1];
    if (live || isLiveContent === true || status === "LIVE_STREAM_OFFLINE") {
      return "unavailable_live";
    }
    if (status.startsWith("AGE_")) return "login_required";
    return "unavailable";
  };
  throw new PluginError(code(), `${status}: ${said.trim()}`);
}

// youtube/src/index.ts
var VIDEO_ID = /^[\w-]{11}$/;
var SEARCH_PARAMS = {
  relevance: "EgIQAQ==",
  viewCount: "CAMSAhAB"
};
var searches = /* @__PURE__ */ new Map();
var KEPT_SEARCHES = 8;
async function search({
  query,
  sort,
  page = 1
}) {
  const params = SEARCH_PARAMS[sort ?? "relevance"] ?? SEARCH_PARAMS.relevance;
  const key = `${params} ${query}`;
  const tokens = searches.get(key) ?? [];
  remember(searches, key, tokens, KEPT_SEARCHES);
  let at = page;
  while (at > 1 && tokens[at] === void 0) at--;
  for (; ; at++) {
    const { tracks, next } = searchPage(
      await innerTube(
        WEB,
        "search",
        at === 1 ? { query, params } : { continuation: tokens[at] }
      )
    );
    tokens[at + 1] = next;
    if (at === page) return { tracks, isEnd: next === void 0 };
    if (next === void 0) return { tracks: [], isEnd: true };
  }
}
function searchPage(json) {
  const page = json;
  const sections = page.contents?.twoColumnSearchResultsRenderer?.primaryContents?.sectionListRenderer?.contents ?? page.onResponseReceivedCommands?.find((c) => c.appendContinuationItemsAction)?.appendContinuationItemsAction?.continuationItems;
  if (!Array.isArray(sections)) {
    throw new PluginError("parse_failure", "search without sections");
  }
  const token = sections.map((s) => s?.continuationItemRenderer?.continuationEndpoint?.continuationCommand?.token).find((t) => typeof t === "string");
  return {
    // 結果之間夾著廣告與推薦的區塊，只要影片。
    tracks: tracksOf(
      sections.flatMap((s) => s?.itemSectionRenderer?.contents ?? []).flatMap((item) => item?.videoRenderer ? [item.videoRenderer] : []),
      videoTrack
    ),
    next: token
  };
}
function videoTrack(video) {
  return track({
    id: video.videoId,
    title: textOf(video.title),
    author: textOf(video.ownerText),
    duration: textOf(video.lengthText),
    views: textOf(video.viewCountText)
  });
}
function tracksOf(videos, read) {
  const tracks = videos.flatMap((video) => {
    try {
      return [read(video)];
    } catch {
      return [];
    }
  });
  if (videos.length > 0 && tracks.length === 0) {
    throw new PluginError("parse_failure", `none of ${videos.length} videos can be read`);
  }
  return tracks;
}
function track(video) {
  const { id, title } = video;
  if (typeof id !== "string" || !VIDEO_ID.test(id) || typeof title !== "string") {
    throw new PluginError("parse_failure", "a video without an id or a title");
  }
  return {
    id,
    title,
    author: video.author ?? "",
    durationMs: parseDuration(video.duration),
    // 320×180，每支影片都有、沒有黑邊；hq720 是 1280×720，太舊的影片沒有，宿主
    // 會退回小的。都用固定的網址，不用回應裡帶簽名的。
    coverUrl: `https://i.ytimg.com/vi/${id}/mqdefault.jpg`,
    coverLargeUrl: `https://i.ytimg.com/vi/${id}/hq720.jpg`,
    playCount: parseViews(video.views),
    url: `https://www.youtube.com/watch?v=${id}`
  };
}
var given = /* @__PURE__ */ new Map();
var KEPT_GIVEN = 64;
async function resolveStream({
  trackId,
  refused = false
}) {
  const last = given.get(trackId);
  const player = await innerTube(IOS_PRODUCER, "player", {
    videoId: videoId(trackId),
    contentCheckOk: true,
    racyCheckOk: true
  });
  checkPlayable(player);
  const audio = bestAac(player.streamingData?.adaptiveFormats);
  if (audio === void 0) {
    if (player.videoDetails?.isLiveContent === true) {
      throw new PluginError("unavailable_live", "a live stream without audio yet");
    }
    throw new PluginError("source_blocked", "playable, but no AAC with a URL");
  }
  const expire = Number(queryParam(audio.url, "expire"));
  const expiresAtMs = expire > 0 ? expire * 1e3 : void 0;
  const ip = queryParam(audio.url, "ip");
  const lastChance = refused && !changedSince(last, ip);
  if (lastChance && last?.lastChance === true) {
    throw new PluginError("source_blocked", "the media host refuses its own URL");
  }
  remember(given, trackId, { ip, expiresAtMs, lastChance }, KEPT_GIVEN);
  return {
    url: audio.url,
    expiresAtMs,
    codec: /codecs="([^"]+)"/.exec(audio.mimeType)?.[1],
    bitrate: audio.bitrate,
    segmentBase: audio.segmentBase,
    blockedIfRefused: lastChance
  };
}
function changedSince(last, ip) {
  if (last?.expiresAtMs !== void 0 && last.expiresAtMs <= Date.now()) return true;
  return last?.ip !== void 0 && ip !== void 0 && last.ip !== ip;
}
function bestAac(formats) {
  const found = [];
  for (const format of Array.isArray(formats) ? formats : []) {
    const { url, mimeType, bitrate, isDrc, audioTrack, initRange, indexRange } = format ?? {};
    if (typeof url === "string" && typeof mimeType === "string" && /^audio\/mp4\b.*mp4a/.test(mimeType) && typeof bitrate === "number" && isDrc !== true && audioTrack?.audioIsDefault !== false) {
      const initialization = byteRange(initRange);
      const index = byteRange(indexRange);
      found.push({
        url,
        mimeType,
        bitrate,
        segmentBase: initialization && index ? { initialization, indexRange: index } : void 0
      });
    }
  }
  return found.sort((a, b) => b.bitrate - a.bitrate)[0];
}
function byteRange(range) {
  const { start, end } = range ?? {};
  const text = `${start}-${end}`;
  return /^\d+-\d+$/.test(text) ? text : void 0;
}
function queryParam(url, name) {
  const value = new RegExp(`[?&]${name}=([^&#]+)`).exec(url)?.[1];
  return value === void 0 ? void 0 : decodeURIComponent(value);
}
async function trackInfo({
  trackId
}) {
  const page = await innerTube(WEB, "next", { videoId: videoId(trackId) });
  const contents = page.contents?.twoColumnWatchNextResults?.results?.results?.contents;
  const primary = contents?.find((c) => c.videoPrimaryInfoRenderer)?.videoPrimaryInfoRenderer;
  if (primary === void 0) {
    throw new PluginError("unavailable", "a watch page without the video");
  }
  const secondary = contents?.find(
    (c) => c.videoSecondaryInfoRenderer
  )?.videoSecondaryInfoRenderer;
  const like = primary.videoActions?.menuRenderer?.topLevelButtons?.find(
    (b) => b.segmentedLikeDislikeButtonViewModel
  )?.segmentedLikeDislikeButtonViewModel;
  const views = primary.viewCount?.videoViewCountRenderer;
  const description = secondary?.attributedDescription?.content;
  return {
    publishedAtMs: parseDate(textOf(primary.dateText)),
    playCount: views?.isLive === true ? void 0 : digits(views?.originalViewCount),
    likeCount: digits(like?.likeCountEntity?.likeCountIfIndifferentNumber),
    description: typeof description === "string" ? description : void 0
  };
}
var NEW_THIS_WEEK = "OLPPnm121Qlcoo7kKykmswKG0IepmDUVpag";
async function charts({ chartId, limit }) {
  const list = await innerTube(WEB, "browse", {
    browseId: chartId === "new-this-week" ? `VL${NEW_THIS_WEEK}` : await videoChart()
  });
  return { tracks: tracksOf(playlistVideos(list).videos, lockupTrack).slice(0, limit) };
}
async function videoChart() {
  const page = await innerTube(WEB_REMIX, "browse", {
    browseId: "FEmusic_charts"
  });
  if (notOffered(page)) {
    throw new PluginError("unavailable_region", "YouTube Music is not offered here");
  }
  const browseId = (sectionsOf(page.contents?.singleColumnBrowseResultsRenderer) ?? []).flatMap((s) => s?.musicCarouselShelfRenderer?.contents ?? []).map((c) => c?.musicTwoRowItemRenderer?.navigationEndpoint?.browseEndpoint?.browseId).find((id) => typeof id === "string" && id.startsWith("VLPL"));
  if (browseId === void 0) {
    throw new PluginError("parse_failure", "the charts page links to no playlist");
  }
  return browseId;
}
function notOffered(page) {
  return (sectionsOf(page.contents?.singleColumnBrowseResultsRenderer) ?? []).flatMap((s) => s?.itemSectionRenderer?.contents ?? []).some(
    (item) => item?.messageRenderer?.icon?.iconType === "MUSIC_UNAVAILABLE" || /\bavailable in your (country|region)\b/i.test(
      textOf(item?.messageRenderer?.text) ?? ""
    )
  );
}
async function recommendedPlaylists({
  limit
}) {
  const page = await innerTube(WEB_REMIX, "browse", {
    browseId: "FEmusic_home"
  });
  if (notOffered(page)) return { playlists: (await channelPlaylists()).slice(0, limit) };
  const sections = sectionsOf(page.contents?.singleColumnBrowseResultsRenderer);
  if (!Array.isArray(sections)) {
    throw new PluginError("parse_failure", "the home page has no sections");
  }
  const playlists = sections.flatMap((s) => s?.musicCarouselShelfRenderer?.contents ?? []).flatMap((c) => homePlaylist(c?.musicTwoRowItemRenderer) ?? []);
  if (playlists.length === 0) {
    throw new PluginError(
      "parse_failure",
      `no playlists in the ${sections.length} sections of the home page`
    );
  }
  return { playlists: playlists.slice(0, limit) };
}
var OFFICIAL = "RDCLAK";
var MUSIC_CHANNEL = "UC-9-kyTW8ZkZNDHQJ6FgpwQ";
async function channelPlaylists() {
  const page = await innerTube(WEB, "browse", { browseId: MUSIC_CHANNEL });
  const playlists = /* @__PURE__ */ new Map();
  const rows = page.contents?.twoColumnBrowseResultsRenderer?.tabs?.[0]?.tabRenderer?.content?.richGridRenderer?.contents ?? [];
  for (const item of rows.flatMap(
    (row) => row?.richSectionRenderer?.content?.richShelfRenderer?.contents ?? []
  )) {
    const lockup = item?.richItemRenderer?.content?.lockupViewModel;
    const id = lockup?.contentId;
    const title = lockup?.metadata?.lockupMetadataViewModel?.title?.content;
    if (typeof id !== "string" || !id.startsWith(OFFICIAL) || !PLAYLIST_ID.test(id) || typeof title !== "string" || title.trim() === "" || playlists.has(id)) {
      continue;
    }
    const sources = lockup?.contentImage?.collectionThumbnailViewModel?.primaryThumbnail?.thumbnailViewModel?.image?.sources ?? [];
    if (!Array.isArray(sources)) continue;
    const covers = sources.map((s) => s?.url).filter((url) => typeof url === "string").filter((url) => /^https?:\/\/[^/]/.test(url));
    playlists.set(id, {
      id,
      title: title.trim(),
      author: "YouTube Music",
      coverUrl: covers[0],
      coverLargeUrl: covers[1] ?? covers[0],
      url: playlistUrl(id)
    });
  }
  if (playlists.size === 0) {
    throw new PluginError("parse_failure", "no official playlists on the music channel");
  }
  return [...playlists.values()];
}
function homePlaylist(item) {
  const browseId = item?.navigationEndpoint?.browseEndpoint?.browseId;
  const title = textOf(item?.title)?.trim();
  if (typeof browseId !== "string" || !/^VL(PL|RDCLAK)/.test(browseId) || !title) {
    return void 0;
  }
  const id = browseId.slice(2);
  if (!PLAYLIST_ID.test(id)) return void 0;
  const official = id.startsWith(OFFICIAL);
  const subtitle = textOf(item?.subtitle) ?? "";
  const parts = official ? [] : subtitle.split(" • ");
  const covers = (item?.thumbnailRenderer?.musicThumbnailRenderer?.thumbnail?.thumbnails ?? []).map((t) => t?.url).filter((url) => typeof url === "string").filter((url) => /^https?:\/\/[^/]/.test(url));
  return {
    id,
    title,
    author: official ? "YouTube Music" : parts.find((part) => part !== "" && parseViews(part) === void 0),
    description: official ? subtitle : void 0,
    coverUrl: covers[0],
    coverLargeUrl: covers.at(-1),
    playCount: parts.map(parseViews).find((views) => views !== void 0),
    url: playlistUrl(id)
  };
}
function playlistUrl(id) {
  return `https://www.youtube.com/playlist?list=${id}`;
}
var PLAYLIST_ID = /^[\w-]{2,64}$/;
var PAGE_TOKEN = /^(\d+)\/(\d*)\/([\w-]*)\/(.+)$/s;
var KEPT_IDS = 1200;
async function readPlaylist({
  playlistId,
  pageToken
}) {
  if (!PLAYLIST_ID.test(playlistId)) {
    throw new PluginError("not_found", "not a YouTube playlist id");
  }
  const token = pageToken === void 0 ? void 0 : PAGE_TOKEN.exec(pageToken);
  if (token === null) {
    throw new PluginError("parse_failure", "not a page token of this plugin");
  }
  const page = await innerTube(
    WEB,
    "browse",
    token ? { continuation: token[4] } : { browseId: `VL${playlistId}` }
  );
  const { videos: given2, next } = playlistVideos(page);
  if (next !== void 0 && next === token?.[4]) {
    throw new PluginError("parse_failure", "the next page is this page again");
  }
  const official = playlistId.startsWith(OFFICIAL);
  const read = token?.[3]?.match(/.{11}/g) ?? [];
  const videos = official ? given2.filter((v) => !read.includes(v.contentId)) : given2;
  const tracks = tracksOf(videos, lockupTrack);
  const unavailableCount = videos.length - tracks.length + hiddenVideos(page);
  const playlist = token ? void 0 : playlistHeader(page, playlistId, videos.map((v) => v.contentId)[0]);
  const total = token ? token[2] ? Number(token[2]) : void 0 : playlist?.trackCount;
  const counted = Number(token?.[1] ?? 0) + tracks.length + unavailableCount;
  const more = next !== void 0 && videos.length > 0 && counted < (total ?? Infinity);
  const seen = videos.map((v) => v.contentId).filter((id) => VIDEO_ID.test(`${id}`));
  const ids = official ? [...read, ...seen].slice(-KEPT_IDS).join("") : "";
  return {
    playlist,
    tracks,
    unavailableCount,
    nextPageToken: more ? `${counted}/${total ?? ""}/${ids}/${next}` : void 0
  };
}
function playlistVideos(page) {
  const sections = [
    ...sectionsOf(page.contents?.twoColumnBrowseResultsRenderer) ?? [],
    ...(page.onResponseReceivedActions ?? []).flatMap(
      (a) => a?.appendContinuationItemsAction?.continuationItems ?? []
    )
  ];
  const items = sections.flatMap((s) => [s, ...s?.itemSectionRenderer?.contents ?? []]);
  const next = items.map(
    (s) => s?.continuationItemViewModel?.continuationCommand?.innertubeCommand?.continuationCommand?.token
  ).find((t) => typeof t === "string");
  return {
    videos: items.flatMap((c) => c?.lockupViewModel ? [c.lockupViewModel] : []).filter((v) => v.contentType === "LOCKUP_CONTENT_TYPE_VIDEO"),
    next
  };
}
function hiddenVideos(page) {
  for (const alert of page.alerts ?? []) {
    const match = /^([\d,]+) unavailable videos? /.exec(
      textOf(alert?.alertWithButtonRenderer?.text) ?? ""
    );
    if (match) return Number(match[1].replaceAll(",", ""));
  }
  return 0;
}
function playlistHeader(page, id, firstVideo) {
  const header = page.header?.pageHeaderRenderer?.content?.pageHeaderViewModel;
  const official = page.header?.playlistHeaderRenderer;
  const title = header?.title?.dynamicTextViewModel?.text?.content ?? textOf(official?.title);
  if (typeof title !== "string" || title === "") {
    const error = (page.alerts ?? []).some((a) => a?.alertRenderer?.type === "ERROR");
    throw new PluginError(
      error ? "not_found" : "parse_failure",
      "a playlist page without a title"
    );
  }
  const parts = (header?.metadata?.contentMetadataViewModel?.metadataRows ?? []).flatMap((row) => row?.metadataParts ?? []).map((part) => part?.avatarStack?.avatarStackViewModel?.text?.content ?? part?.text?.content).filter((text) => typeof text === "string");
  const description = header?.description?.descriptionPreviewViewModel?.description?.content ?? textOf(official?.descriptionText);
  const cover = typeof firstVideo === "string" && VIDEO_ID.test(firstVideo);
  return {
    id,
    title,
    author: parts.find((part) => part.startsWith("by "))?.slice(3) ?? textOf(official?.ownerText),
    description: typeof description === "string" ? description : void 0,
    // YouTube 自己也是拿第一支影片當封面；回應裡的網址帶簽名，不用。
    coverUrl: cover ? `https://i.ytimg.com/vi/${firstVideo}/mqdefault.jpg` : void 0,
    coverLargeUrl: cover ? `https://i.ytimg.com/vi/${firstVideo}/hq720.jpg` : void 0,
    trackCount: [...parts, textOf(official?.numVideosText) ?? ""].map(parseVideoCount).find((n) => n !== void 0),
    // 官方歌單一律寫「No views」，不給。
    playCount: parts.map(parseViews).find((n) => n !== void 0),
    url: playlistUrl(id)
  };
}
function parseVideoCount(text) {
  if (/^no videos$/i.test(text)) return 0;
  const match = /^([\d,]+) videos?$/i.exec(text);
  return match ? Number(match[1].replaceAll(",", "")) : void 0;
}
function sectionsOf(tabs) {
  return tabs?.tabs?.[0]?.tabRenderer?.content?.sectionListRenderer?.contents;
}
function lockupTrack(video) {
  const metadata = video.metadata?.lockupMetadataViewModel;
  const rows = (metadata?.metadata?.contentMetadataViewModel?.metadataRows ?? []).map(
    (row) => (row.metadataParts ?? []).map((part) => part.text?.content).filter((text) => typeof text === "string")
  );
  return track({
    id: video.contentId,
    title: metadata?.title?.content,
    author: rows[0]?.[0],
    duration: (video.contentImage?.thumbnailViewModel?.overlays ?? []).flatMap((o) => o.thumbnailBottomOverlayViewModel?.badges ?? []).map((b) => b.thumbnailBadgeViewModel?.text).filter((text) => typeof text === "string").find((text) => parseDuration(text) !== void 0),
    views: rows.slice(1).flat().find((text) => parseViews(text) !== void 0)
  });
}
async function innerTube(client, endpoint, request) {
  const res = await host.http.request({
    url: `https://${client.host}/youtubei/v1/${endpoint}?prettyPrint=false`,
    method: "POST",
    headers: {
      "Content-Type": "application/json",
      "User-Agent": client.userAgent,
      "X-YouTube-Client-Name": `${client.id}`,
      "X-YouTube-Client-Version": client.context.clientVersion
    },
    body: JSON.stringify({
      // 固定用英文：播放數、日期與不能播的原因都是照英文讀的。
      context: { client: { hl: "en", userAgent: client.userAgent, ...client.context } },
      ...request
    })
  });
  if (res.status !== 200) {
    throw new PluginError(httpError(res.status, endpoint), `${endpoint}: HTTP ${res.status}`);
  }
  try {
    return JSON.parse(res.body);
  } catch {
    throw new PluginError("parse_failure", `${endpoint}: not JSON`);
  }
}
function httpError(status, endpoint) {
  if (status >= 500) return "network";
  if (endpoint === "player" || status === 403) return "source_blocked";
  return status === 429 ? "rate_limited" : "parse_failure";
}
function videoId(trackId) {
  if (!VIDEO_ID.test(trackId)) {
    throw new PluginError("not_found", `not a YouTube video id: ${trackId}`);
  }
  return trackId;
}
function remember(map, key, value, limit) {
  map.delete(key);
  map.set(key, value);
  if (map.size > limit) map.delete(map.keys().next().value);
}
function parseDuration(text) {
  if (text === void 0 || !/^\d+(:\d{2}){1,2}$/.test(text)) return void 0;
  const seconds = text.split(":").reduce((total, part) => total * 60 + Number(part), 0);
  return seconds > 0 ? seconds * 1e3 : void 0;
}
var UNITS = { K: 1e3, M: 1e6, B: 1e9 };
function parseViews(text) {
  if (text === void 0) return void 0;
  if (/^no views$/i.test(text)) return 0;
  const match = /^([\d,]+(?:\.\d+)?)([KMB]?) views?$/i.exec(text);
  if (match === null) return void 0;
  const unit = UNITS[match[2].toUpperCase()] ?? 1;
  return Math.round(Number(match[1].replaceAll(",", "")) * unit);
}
var MONTHS = "Jan Feb Mar Apr May Jun Jul Aug Sep Oct Nov Dec".split(" ");
function parseDate(text) {
  const match = /\b([A-Z][a-z]{2}) (\d{1,2}), (\d{4})$/.exec(text ?? "");
  const month = match === null ? -1 : MONTHS.indexOf(match[1]);
  return match === null || month < 0 ? void 0 : Date.UTC(Number(match[3]), month, Number(match[2]), 12);
}
function digits(text) {
  return typeof text === "string" && /^\d+$/.test(text) ? Number(text) : void 0;
}
export {
  charts,
  readPlaylist,
  recommendedPlaylists,
  resolveStream,
  search,
  trackInfo
};
