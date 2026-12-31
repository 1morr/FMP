// netease/src/aes.ts
function double(value) {
  return (value << 1 ^ (value & 128 ? 283 : 0)) & 255;
}
var SBOX = createSbox();
function createSbox() {
  const box = new Array(256).fill(0);
  let p = 1;
  let q = 1;
  do {
    p = p ^ double(p);
    q ^= q << 1;
    q ^= q << 2;
    q ^= q << 4;
    q &= 255;
    if (q & 128) q ^= 9;
    const rotated = q * 257;
    box[p] = (q ^ rotated >> 7 ^ rotated >> 6 ^ rotated >> 5 ^ rotated >> 4 ^ 99) & 255;
  } while (p !== 1);
  box[0] = 99;
  return box;
}
function expandKey(key) {
  const out = [...key];
  let rcon = 1;
  for (let i = 16; i < 176; i += 4) {
    let word = out.slice(i - 4, i);
    if (i % 16 === 0) {
      word = [word[1], word[2], word[3], word[0]].map((b) => SBOX[b]);
      word[0] ^= rcon;
      rcon = double(rcon);
    }
    for (let j = 0; j < 4; j++) out.push(out[i - 16 + j] ^ word[j]);
  }
  return out;
}
function encryptBlock(block, keys) {
  let state = block.map((b, i) => b ^ keys[i]);
  for (let round = 1; round <= 10; round++) {
    const shifted = state.map((_, i) => SBOX[state[(i + 4 * (i % 4)) % 16]]);
    const mixed = round === 10 ? shifted : mixColumns(shifted);
    state = mixed.map((b, i) => b ^ keys[round * 16 + i]);
  }
  return state;
}
function mixColumns(state) {
  return state.map((b, i) => {
    const column = i - i % 4;
    const at = (row) => state[column + (i + row) % 4];
    return double(b) ^ double(at(1)) ^ at(1) ^ at(2) ^ at(3);
  });
}
function aes128EcbEncrypt(message, key) {
  const padding = 16 - message.length % 16;
  const data = [...message, ...new Array(padding).fill(padding)];
  const keys = expandKey(key);
  const out = [];
  for (let i = 0; i < data.length; i += 16) {
    out.push(...encryptBlock(data.slice(i, i + 16), keys));
  }
  return out;
}

// netease/src/bytes.ts
function utf8Bytes(text2) {
  const encoded = encodeURIComponent(text2);
  const bytes = [];
  for (let i = 0; i < encoded.length; i++) {
    if (encoded[i] === "%") {
      bytes.push(Number.parseInt(encoded.slice(i + 1, i + 3), 16));
      i += 2;
    } else {
      bytes.push(encoded.charCodeAt(i));
    }
  }
  return bytes;
}
function hex(bytes) {
  return bytes.map((b) => b.toString(16).padStart(2, "0")).join("");
}

// netease/src/md5.ts
var SHIFTS = [
  [7, 12, 17, 22],
  [5, 9, 14, 20],
  [4, 11, 16, 23],
  [6, 10, 15, 21]
];
var T = Array.from(
  { length: 64 },
  (_, i) => Math.floor(Math.abs(Math.sin(i + 1)) * 2 ** 32)
);
function md5(message) {
  const data = [...message, 128];
  while (data.length % 64 !== 56) data.push(0);
  data.push(...littleEndian(message.length * 8), 0, 0, 0, 0);
  let [a0, b0, c0, d0] = [1732584193, 4023233417, 2562383102, 271733878];
  for (let block = 0; block < data.length; block += 64) {
    const words = Array.from({ length: 16 }, (_, i) => {
      const at = block + i * 4;
      return data[at] | data[at + 1] << 8 | data[at + 2] << 16 | data[at + 3] << 24;
    });
    let [a, b, c, d] = [a0, b0, c0, d0];
    for (let i = 0; i < 64; i++) {
      const round = i >> 4;
      let f;
      let word;
      if (round === 0) {
        f = b & c | ~b & d;
        word = i;
      } else if (round === 1) {
        f = d & b | ~d & c;
        word = (5 * i + 1) % 16;
      } else if (round === 2) {
        f = b ^ c ^ d;
        word = (3 * i + 5) % 16;
      } else {
        f = c ^ (b | ~d);
        word = 7 * i % 16;
      }
      const sum = a + f + T[i] + words[word] | 0;
      const shift = SHIFTS[round][i % 4];
      a = d;
      d = c;
      c = b;
      b = b + (sum << shift | sum >>> 32 - shift) | 0;
    }
    a0 = a0 + a | 0;
    b0 = b0 + b | 0;
    c0 = c0 + c | 0;
    d0 = d0 + d | 0;
  }
  return [a0, b0, c0, d0].flatMap(littleEndian);
}
function littleEndian(word) {
  return [word & 255, word >>> 8 & 255, word >>> 16 & 255, word >>> 24 & 255];
}

// netease/src/eapi.ts
var KEY = utf8Bytes("e82ckenh8dichen8");
var SEPARATOR = "-36cd479b6b5-";
function eapiForm(path, payload) {
  const text2 = JSON.stringify(payload);
  const digest = hex(md5(utf8Bytes(`nobody${path}use${text2}md5forencrypt`)));
  const message = [path, text2, digest].join(SEPARATOR);
  return `params=${hex(aes128EcbEncrypt(utf8Bytes(message), KEY)).toUpperCase()}`;
}

// netease/src/index.ts
var API = "https://music.163.com";
var SEARCH_PATH = "/api/cloudsearch/pc";
var DETAIL_PATH = "/api/v3/song/detail";
var PLAYLIST_PATH = "/api/v6/playlist/detail";
var RECOMMENDED_PATH = "/api/personalized/playlist";
var STREAM_HOST = "https://interface3.music.163.com";
var STREAM_PATH = "/song/enhance/player/url/v1";
var CHARTS = /* @__PURE__ */ new Map([
  ["hot", 3778678],
  ["rising", 19723756],
  ["new", 3779629]
]);
var SEARCH_TYPE_SONG = 1;
var PAGE_SIZE = 20;
var LEVEL = "exhigh";
var REFERER = "https://music.163.com/";
var USER_AGENT = "Mozilla/5.0 (Windows NT 10.0; WOW64) AppleWebKit/537.36 (KHTML, like Gecko) Safari/537.36 Chrome/91.0.4472.164 NeteaseMusicDesktop/3.0.18.203152";
var TRACK_ID = /^[1-9]\d{0,15}$/;
async function search({ query, page = 1 }) {
  const body = await post(API + SEARCH_PATH, form({
    s: query,
    type: SEARCH_TYPE_SONG,
    limit: PAGE_SIZE,
    offset: (page - 1) * PAGE_SIZE,
    total: true
  }));
  const result = record(body.result);
  const songs = list(result.songs);
  const total = count(result.songCount) ?? 0;
  return {
    tracks: songs.map(toTrack),
    isEnd: songs.length === 0 || page * PAGE_SIZE >= total
  };
}
async function charts({ chartId, limit }) {
  const id = CHARTS.get(chartId);
  if (id === void 0) throw new PluginError("not_found", `no such chart: ${chartId}`);
  const body = await post(API + PLAYLIST_PATH, form({ id, n: limit, s: 0 }));
  const playable = bitrates(body);
  const songs = list(record(body.playlist).tracks).slice(0, limit);
  return {
    tracks: songs.map((song) => {
      const { id: songId, fee } = record(song);
      return { ...toTrack(song), access: accessOf(fee, playable.get(songId)) };
    })
  };
}
async function recommendedPlaylists({
  limit
}) {
  const body = await post(API + RECOMMENDED_PATH, form({ limit }));
  const items = list(body.result);
  const playlists = items.flatMap((item) => {
    const playlist = toPlaylist(record(item), record(item).picUrl);
    return playlist === void 0 ? [] : [playlist];
  });
  if (playlists.length === 0) {
    throw new PluginError("parse_failure", `none of ${items.length} playlists can be read`);
  }
  return { playlists };
}
var PLAYLIST_PAGE_SIZE = 200;
var playlistSongs = /* @__PURE__ */ new Map();
var KEPT_PLAYLISTS = 4;
async function readPlaylist({
  playlistId,
  pageToken
}) {
  if (!TRACK_ID.test(playlistId)) {
    throw new PluginError("not_found", "not a netease playlist id");
  }
  if (pageToken !== void 0 && !/^[1-9]\d{0,6}$/.test(pageToken)) {
    throw new PluginError("parse_failure", "not a page token of this plugin");
  }
  const start = Number(pageToken ?? 0);
  let playlist;
  let songs = pageToken === void 0 ? void 0 : playlistSongs.get(playlistId);
  if (songs === void 0) {
    const read = await playlistDetail(playlistId);
    songs = read.songs;
    if (pageToken === void 0) playlist = read.playlist;
  }
  playlistSongs.delete(playlistId);
  playlistSongs.set(playlistId, songs);
  if (playlistSongs.size > KEPT_PLAYLISTS) {
    playlistSongs.delete(playlistSongs.keys().next().value);
  }
  const end = start + PLAYLIST_PAGE_SIZE;
  const asked = songs.slice(start, end);
  const tracks = await songsById(asked);
  return {
    playlist,
    tracks,
    unavailableCount: asked.length - tracks.length,
    nextPageToken: end < songs.length ? String(end) : void 0
  };
}
async function playlistDetail(id) {
  const body = await post(API + PLAYLIST_PATH, form({ id, n: 0, s: 0 }), {
    404: "not_found"
  });
  const detail = record(body.playlist);
  const playlist = toPlaylist(detail, detail.coverImgUrl);
  if (playlist === void 0 || !Array.isArray(detail.trackIds)) {
    throw new PluginError("parse_failure", "a playlist without a name or its song ids");
  }
  return { playlist, songs: detail.trackIds.map((song) => record(song).id) };
}
async function songsById(ids) {
  const known = ids.filter((id) => count(id));
  if (known.length === 0) return [];
  let body;
  try {
    const c = JSON.stringify(known.map((id) => ({ id })));
    body = await post(API + DETAIL_PATH, form({ c }), { 404: "not_found" });
  } catch (e) {
    if (e instanceof PluginError && e.code === "not_found") return [];
    throw e;
  }
  const songs = list(body.songs);
  const playable = bitrates(body);
  const byId = /* @__PURE__ */ new Map();
  for (const song of songs) {
    try {
      const { id, fee } = record(song);
      byId.set(id, { ...toTrack(song), access: accessOf(fee, playable.get(id)) });
    } catch {
    }
  }
  if (songs.length > 0 && byId.size === 0) {
    throw new PluginError("parse_failure", `none of ${songs.length} songs can be read`);
  }
  return ids.flatMap((id) => byId.get(id) ?? []);
}
function bitrates(body) {
  return new Map(
    list(body.privileges).map((item) => [record(item).id, count(record(item).pl)])
  );
}
function toPlaylist(item, picture) {
  const id = count(item.id);
  const title = text(item.name);
  if (!id || title === void 0) return void 0;
  return {
    id: String(id),
    title,
    author: text(record(item.creator).nickname),
    description: text(item.description),
    coverUrl: coverUrl(picture, 320),
    coverLargeUrl: coverUrl(picture, 720),
    trackCount: count(item.trackCount),
    playCount: count(item.playCount),
    url: `https://music.163.com/playlist?id=${id}`
  };
}
async function trackInfo({ trackId }) {
  const { song } = await songDetail(checkedId(trackId));
  const publishedAtMs = count(song.publishTime);
  return {
    album: text(record(song.al).name),
    publishedAtMs: publishedAtMs === 0 ? void 0 : publishedAtMs
  };
}
async function resolveStream({
  trackId
}) {
  const id = checkedId(trackId);
  const body = await post(
    `${STREAM_HOST}/eapi${STREAM_PATH}`,
    eapiForm(`/api${STREAM_PATH}`, { ids: [id], level: LEVEL, encodeType: "flac" })
  );
  const stream = record(list(body.data)[0]);
  const url = text(stream.url);
  if (url === void 0) throw await whyUnplayable(id, stream);
  if (stream.freeTrialInfo != null) {
    throw new PluginError("unavailable_trial_only", "only a trial clip");
  }
  const expiresIn = count(stream.expi);
  const bitrate = count(stream.br);
  return {
    // 回的是 http，同一個網址用 https 也收；宿主只收 https（決定 0165）。
    url: url.replace(/^http:/, "https:"),
    headers: { Referer: REFERER, "User-Agent": USER_AGENT },
    expiresAtMs: expiresIn ? Date.now() + expiresIn * 1e3 : void 0,
    codec: codecOf(stream.type),
    bitrate: bitrate || void 0
  };
}
var FEE_MEMBERSHIP = 1;
var FEE_ALBUM = 4;
function accessOf(fee, bitrate) {
  if (bitrate) return void 0;
  if (fee === FEE_MEMBERSHIP) return "membership";
  if (fee === FEE_ALBUM) return "purchase";
  return bitrate === 0 ? "unavailable" : void 0;
}
var FLAG_NO_RIGHTS = 256;
var NEEDS_LOGIN = /* @__PURE__ */ new Set([301, 403, 404]);
async function whyUnplayable(id, stream) {
  const { song, privilege } = await songDetail(id);
  const detail = `no url: code ${String(stream.code)}, flag ${String(stream.flag)}, fee ${String(song.fee)}`;
  if (privilege.toast === true) return new PluginError("unavailable_region", detail);
  if (song.fee === FEE_MEMBERSHIP) {
    return new PluginError("unavailable_membership_required", detail);
  }
  if (song.fee === FEE_ALBUM) return new PluginError("unavailable_trial_only", detail);
  if (((count(stream.flag) ?? 0) & FLAG_NO_RIGHTS) !== 0 || !NEEDS_LOGIN.has(stream.code)) {
    return new PluginError("unavailable", detail);
  }
  return new PluginError("login_required", detail);
}
async function songDetail(id) {
  const body = await post(API + DETAIL_PATH, form({ c: JSON.stringify([{ id }]) }));
  const song = list(body.songs)[0];
  if (song === void 0) throw new PluginError("not_found", `no song ${id}`);
  return { song: record(song), privilege: record(list(body.privileges)[0]) };
}
function toTrack(item) {
  const song = record(item);
  const id = count(song.id);
  const title = text(song.name);
  if (!id || title === void 0) {
    throw new PluginError("parse_failure", "a song without id or name");
  }
  const picture = record(song.al).picUrl;
  return {
    id: String(id),
    title,
    author: list(song.ar).map((artist) => text(record(artist).name)).filter((name) => name !== void 0).join(", "),
    durationMs: count(song.dt) || void 0,
    coverUrl: coverUrl(picture, 160),
    coverLargeUrl: coverUrl(picture, 720),
    // 不用網站自己的 `/#/song?id=`：宿主不收帶 `#` 的網址，這個開到同一頁。
    url: `https://music.163.com/song?id=${id}`
  };
}
function coverUrl(picture, size) {
  const match = typeof picture === "string" ? /^https?:\/\/([^?#]+)/.exec(picture) : null;
  return match ? `https://${match[1]}?param=${size}y${size}` : void 0;
}
function codecOf(type) {
  switch (typeof type === "string" ? type.toLowerCase() : void 0) {
    case "mp3":
      return "mp3";
    case "m4a":
    case "aac":
      return "mp4a.40.2";
    case "flac":
      return "flac";
    default:
      return void 0;
  }
}
function checkedId(trackId) {
  if (!TRACK_ID.test(trackId)) {
    throw new PluginError("not_found", `not a netease track id: ${trackId}`);
  }
  return Number(trackId);
}
var RATE_LIMITED = /* @__PURE__ */ new Set([429, 460, 462]);
async function post(url, body, meanings = {}) {
  const res = await host.http.request({
    url,
    method: "POST",
    headers: {
      "User-Agent": USER_AGENT,
      Referer: REFERER,
      Origin: "https://music.163.com",
      Accept: "application/json, text/plain, */*",
      "Content-Type": "application/x-www-form-urlencoded"
    },
    body
  });
  if (RATE_LIMITED.has(res.status)) {
    throw new PluginError("rate_limited", `HTTP ${res.status}`);
  }
  if (res.status !== 200) throw new PluginError("network", `HTTP ${res.status}`);
  let json;
  try {
    json = record(JSON.parse(res.body));
  } catch {
    throw new PluginError("parse_failure", "response is not JSON");
  }
  const { code } = json;
  if (code === 200) return json;
  const detail = `code ${String(code)}: ${String(json.message ?? json.msg)}`;
  if (typeof code === "number" && RATE_LIMITED.has(Math.abs(code))) {
    throw new PluginError("rate_limited", detail);
  }
  const meaning = typeof code === "number" ? meanings[code] : void 0;
  if (meaning !== void 0) throw new PluginError(meaning, detail);
  if (code === 301) throw new PluginError("login_required", detail);
  throw new PluginError("parse_failure", detail);
}
function form(fields) {
  return Object.entries(fields).map(([name, value]) => `${name}=${encodeURIComponent(value)}`).join("&");
}
function record(value) {
  return typeof value === "object" && value !== null ? value : {};
}
function list(value) {
  return Array.isArray(value) ? value : [];
}
function text(value) {
  return typeof value === "string" && value.trim() !== "" ? value : void 0;
}
function count(value) {
  return Number.isSafeInteger(value) && value >= 0 ? value : void 0;
}
export {
  charts,
  readPlaylist,
  recommendedPlaylists,
  resolveStream,
  search,
  trackInfo
};
