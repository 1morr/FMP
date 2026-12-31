// 宿主給插件的 API（ADR 0038）。插件跑在 fjs 引擎裡，只有這些全域與 ES2023
// 內建：沒有 fetch、require、檔案系統與 socket（app/lib/plugins/src/js_engine.dart）。
// 改這裡要同時改 Dart 端：錯誤代碼對照 plugin_error.dart，宿主 API 對照
// js_engine.dart 的 prelude，插件能力的參數與回傳值對照 plugin_host.dart。

/** 插件回報錯誤用的固定代碼，宿主轉成錯誤分類（brief〈錯誤、log 與診斷〉）。 */
type PluginErrorCode =
  | 'network'
  | 'rate_limited'
  | 'login_required'
  | 'credential_invalid'
  | 'verification_required'
  /** 整個音源現在播不了（擋掉了播放方式），換一首也一樣：宿主停下並提示，不跳下一首。 */
  | 'source_blocked'
  /** 這首不能播，音源沒說原因或說的認不得；說得出原因的用下面幾個。 */
  | 'unavailable'
  /**
   * 這首在這個地區不能播。`charts` 丟它是這張榜（manifest 的 `service`）在這個網路位置不
   * 提供：宿主不顯示這張榜、說明原因，隔很久才再問。
   */
  | 'unavailable_region'
  | 'unavailable_copyright'
  | 'unavailable_membership_required'
  | 'unavailable_trial_only'
  /** 上傳者設成私人。 */
  | 'unavailable_private'
  /** 正在直播或還沒開播。 */
  | 'unavailable_live'
  | 'not_found'
  | 'parse_failure'
  | 'unsupported';

/**
 * 插件丟這個錯誤回報失敗。宿主自己的失敗也以它交給插件：連不上、逾時是
 * `network`；連 manifest 沒宣告的網域是 `domain_not_allowed`。
 */
declare class PluginError extends Error {
  constructor(code: PluginErrorCode, message?: string);
  readonly code: PluginErrorCode | 'domain_not_allowed';
}

interface HostHttpRequest {
  /** 只收 https，主機要在 manifest 的 domains 裡；轉址由宿主跟，同樣檢查。 */
  url: string;
  /** 沒給是 GET；其他方法丟 PluginError('unsupported')。 */
  method?: 'GET' | 'POST';
  /**
   * 可以自訂 User-Agent、Cookie；Host、Content-Length、Transfer-Encoding、
   * Connection 由宿主管，給了丟 PluginError('unsupported')。
   */
  headers?: Record<string, string>;
  /**
   * POST 的內容，以 UTF-8 送出；GET 不能有。格式寫在 Content-Type（表單是
   * application/x-www-form-urlencoded，JSON 是 application/json），沒給是
   * text/plain;charset=UTF-8（照 Fetch API）。
   */
  body?: string;
}

interface HostHttpResponse {
  /** 任何狀態碼都照實交回，由插件判斷。 */
  status: number;
  body: string;
}

declare const host: {
  readonly http: {
    /**
     * 欄位名照 Fetch API。連不上、逾時丟 PluginError('network')，宿主不重送。
     * 轉址照 Fetch：301、302、303 的 POST 改成不帶內容的 GET；307、308 照原樣
     * 再送，但換了主機就丟 PluginError('network')，沒有內容也一樣。換主機時 header
     * 只留 User-Agent、Referer、Origin、Accept、Accept-Language，其他的（Cookie、
     * Authorization、X-Goog-Visitor-Id 等）都丟掉。回應的 header（例如 Set-Cookie）不交給插件。
     */
    request(req: HostHttpRequest): Promise<HostHttpResponse>;
  };
};

/** 曲目（GLOSSARY.md）。id 的格式由插件決定，宿主不解讀。 */
interface PluginTrack {
  id: string;
  title: string;
  /** 歌手或上傳者。 */
  author: string;
  durationMs?: number;
  /** 封面圖的 http(s) 網址；宿主不經網路層直接載入（ARCHITECTURE〈快取〉）。 */
  coverUrl?: string;
  /** 播放頁用的大封面網址，規則同 `coverUrl`；沒給時播放頁用 `coverUrl`。 */
  coverLargeUrl?: string;
  /** 播放數，非負整數；不知道就不給。給了不合格的值，整次搜尋算解析失敗。 */
  playCount?: number;
  /**
   * 這首曲目所屬影片的分 P 數，正整數；不知道就不給。大於 1 且插件宣告了
   * `listParts` 時，畫面標分 P 數、可以展開（ADR 0039）。給了不合格的值，整次
   * 搜尋算解析失敗。
   */
  partCount?: number;
  /**
   * 曲目在音源網站上的頁面，http(s) 的絕對網址；有網址才出現「複製連結」與
   * 「在瀏覽器開啟」。給了不合格的值，整次搜尋算解析失敗。
   */
  url?: string;
  /**
   * 存取等級（GLOSSARY.md）：現在的身分為什麼聽不到整首。要先成為會員（membership）、
   * 要買下（purchase），或音源不給聽而分不出原因（unavailable）。聽得到、或不知道，就
   * 不給：宿主照常問 resolveStream。給了的，整份播歌單時不放進佇列。目前只有
   * readPlaylist 的看。
   *
   * 只對讀的當下的身分有效，宿主會連歌單一起存：登入、登出或會員變了，宿主要重讀。
   */
  access?: 'membership' | 'purchase' | 'unavailable';
}

/**
 * 搜尋的排序（ADR 0039），名字照 YouTube Data API search.list 的 `order`：
 * 綜合排序、最多播放、最新發布。
 */
type SearchSort = 'relevance' | 'viewCount' | 'date';

/** 插件能力 search。 */
interface SearchRequest {
  query: string;
  /**
   * 排序。宿主只傳 manifest 的 `searchSorts` 宣告過的值；沒給就用插件自己的
   * 預設（`searchSorts` 的第一個）。
   */
  sort?: SearchSort;
  /** 第幾頁，從 1 起；宿主一律會給，沒給當成 1。 */
  page?: number;
}

interface SearchResponse {
  tracks: PluginTrack[];
  /**
   * true 表示沒有下一頁（照 MusicFree 插件搜尋的 `isEnd`）。沒給當成 true，
   * 不分頁的插件不會被一直載入；給了不是 boolean，整次搜尋算解析失敗。
   */
  isEnd?: boolean;
}

/** 插件能力 resolveStream：把一首曲目解析成串流（GLOSSARY.md）。 */
interface ResolveStreamRequest {
  /** 搜尋等插件能力回傳的 PluginTrack.id。 */
  trackId: string;
  /**
   * true 表示媒體伺服器拒絕了上次給的網址（HTTP 401、403、410），宿主要換一條
   * 新的。其他時候不給：過期、連不上、別的狀態碼、內容或轉址不能用時也會要新的，
   * 但那可能只是這一首的問題。換來的若是最後一次機會，標
   * ResolveStreamResponse.blockedIfRefused；已經知道沒用就丟 PluginError('source_blocked')。
   */
  refused?: boolean;
}

/** 串流。欄位命名參考 Spotube 插件的音訊來源（url、codec、bitrate）。 */
interface ResolveStreamResponse {
  /**
   * https 的絕對網址，可以直接播放；主機要在 manifest 的 mediaDomains 裡，連接埠
   * 不限，不能帶帳密，也不能是 HLS、DASH 的清單。url 與 backupUrls 裡不合的由
   * 宿主丟掉，用剩下的第一個；都不合，這首就播不了。
   */
  url: string;
  /**
   * 同一個檔案的其他網址（規則同 url），依優先順序。url 連不上時宿主照
   * 順序換著用，從同一個位元組接著要，所以檔案長度與 segmentBase 要和 url 的
   * 一樣；headers、expiresAtMs 也共用。沒有就不給；給了格式不對，整次解析算
   * 失敗。
   */
  backupUrls?: string[];
  /**
   * 播放時請求 url 要帶的 header。只能是 User-Agent、Referer、Origin、Accept、
   * Accept-Language（不分大小寫）；給了別的，例如 Cookie、Authorization，這首就
   * 播不了。Range 由宿主加。
   */
  headers?: Record<string, string>;
  /** 網址失效的時間（unix 毫秒）；不知道就不給。 */
  expiresAtMs?: number;
  /** RFC 6381 的 codec 字串，例如 AAC-LC 的 'mp4a.40.2'。 */
  codec?: string;
  /** 位元率（bit/s）。 */
  bitrate?: number;
  /**
   * true 表示這條也被媒體伺服器拒絕（ResolveStreamRequest.refused 的那幾種狀態碼）
   * 時，就是整個音源被擋：宿主一分鐘內不再要新的，當成 'source_blocked' 停下並
   * 提示。過了一分鐘才被拒絕照常帶著 refused 再問。沒給時當成這一首播不了、跳下
   * 一首。
   */
  blockedIfRefused?: boolean;
  /**
   * 串流是單檔 fragmented MP4 時，init（ftyp、moov）與 sidx 的位置：含頭尾的
   * 位元組範圍 '<first>-<last>'，命名照 MPEG-DASH 的 SegmentBase（ADR 0040）。
   * 不知道就不給；給了格式不對，整次解析算失敗。
   */
  segmentBase?: { initialization: string; indexRange: string };
}

/** 插件能力 listParts：列出一首曲目所屬影片的全部分 P。 */
interface ListPartsRequest {
  /** 影片裡任一個分 P 的 PluginTrack.id。 */
  trackId: string;
}

/** 一個分 P，宿主把它當成一首獨立的曲目（GLOSSARY.md）。 */
interface PluginPart {
  /** 分 P 的曲目 id，格式同 PluginTrack.id；不能和同一回應裡的其他分 P 重複。 */
  id: string;
  /** 分 P 的標題。 */
  title: string;
  durationMs?: number;
  /** 分 P 在音源網站上的頁面，http(s) 的絕對網址。 */
  url?: string;
}

interface ListPartsResponse {
  /** 依分 P 的順序；不能是空的。作者與封面由宿主沿用傳入曲目的。 */
  parts: PluginPart[];
}

/**
 * 插件能力 trackInfo：一首曲目的曲目資訊（GLOSSARY.md，ADR 0039）。欄位名
 * 照 YouTube Data API videos 的 snippet.publishedAt、description 與
 * statistics.likeCount、commentCount；播放數同 PluginTrack.playCount。
 */
interface TrackInfoRequest {
  /** 搜尋等插件能力回傳的 PluginTrack.id。 */
  trackId: string;
}

/**
 * 每個欄位都選填：給不了就不給，畫面不顯示那一列；空白的字串宿主當成沒給。
 * 時長、網址、作者、封面在 PluginTrack 上，不在這裡重給。
 */
interface TrackInfoResponse {
  /** 專輯名稱。 */
  album?: string;
  /** 發佈時間（unix 毫秒），整數。 */
  publishedAtMs?: number;
  /** 播放數、點讚數、評論數：非負整數。 */
  playCount?: number;
  likeCount?: number;
  commentCount?: number;
  /** 簡介，可以有多行。 */
  description?: string;
}

/**
 * 插件能力 charts：這個插件的一張排行榜（GLOSSARY.md〈排行榜〉，ADR 0039），
 * 不需登入。有哪些榜、叫什麼在 manifest 的 `charts`。這個地區不提供的榜丟
 * PluginError('unavailable_region')。
 */
interface ChartsRequest {
  /** 哪一張：manifest 的 `charts` 裡的 `id`。 */
  chartId: string;
  /** 前幾名；宿主一律會給（App 要 100）。榜沒有這麼多首就全給。 */
  limit: number;
}

interface ChartsResponse {
  /**
   * 依名次，第一個是第 1 名；規則同 SearchResponse.tracks。給多了宿主只取前
   * `limit` 名；空的或 id 重複，整次算解析失敗。
   */
  tracks: PluginTrack[];
}

/**
 * 音源上的一張歌單（GLOSSARY.md〈遠端歌單〉）的外觀，不含曲目。文字太長由宿主截短；
 * 選填的欄位不知道就不給，給了不合格的值整次算解析失敗。
 */
interface PluginPlaylist {
  /** 格式由插件決定，宿主不解讀，只交回 readPlaylist；最長 256 個字元。 */
  id: string;
  title: string;
  /** 建立者。 */
  author?: string;
  description?: string;
  /** 封面與大封面的 http(s) 網址，規則同 PluginTrack。 */
  coverUrl?: string;
  coverLargeUrl?: string;
  /** 音源標示的首數，非負整數，含下架、聽不到的。 */
  trackCount?: number;
  playCount?: number;
  /** 歌單在音源網站上的頁面。 */
  url?: string;
}

/**
 * 插件能力 recommendedPlaylists：音源推薦的公開歌單，不分頁。沒登入時推薦的多半播不了，
 * 就在 manifest 的 `needsLogin` 列出它：宿主沒有這個音源的登入身分時不問，也不顯示。
 */
interface RecommendedPlaylistsRequest {
  /** 最多幾張；宿主一律會給。 */
  limit: number;
}

interface RecommendedPlaylistsResponse {
  /** 依音源的順序。給多了宿主只取前 `limit` 張，id 重複的只留第一張。空的算解析失敗。 */
  playlists: PluginPlaylist[];
}

/** 插件能力 readPlaylist：讀一張歌單的一頁。 */
interface ReadPlaylistRequest {
  playlistId: string;
  /** 上一頁回的 `nextPageToken`；沒給是第一頁。 */
  pageToken?: string;
}

/**
 * 分頁照 YouTube Data API playlistItems.list 的 `pageToken`、`nextPageToken`。全部
 * 讀完時，每頁的 `tracks` 與 `unavailableCount` 加起來要等於 `playlist.trackCount`。
 */
interface ReadPlaylistResponse {
  /** 第一頁必給，id 要和問的一樣；之後的頁不用給。 */
  playlist?: PluginPlaylist;
  /** 照歌單的順序，同一首可以重複；規則同 SearchResponse.tracks。一頁最多 500 首。 */
  tracks: PluginTrack[];
  /** 這一頁少了幾首：下架、被隱藏、讀不懂的。少給一定要算在這裡；沒給是 0。 */
  unavailableCount?: number;
  /**
   * 下一頁的權杖，沒給就是讀完了。引擎可能在兩頁之間重開，權杖要帶夠接著讀的資料。
   * 宿主原樣交回、不寫 log；插件也不要把它放進錯誤訊息或網址。最長 16384 個字元。
   */
  nextPageToken?: string;
}
