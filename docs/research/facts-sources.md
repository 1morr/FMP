# 事實：音源

查證過的外部事實，一條一個編號，編號不重用。可信度標記與 `legacy:`、`archive:` 的意思見 [brief〈事實索引〉](../design-brief.md)。

## 事實

### Bilibili

- **F1** 匿名請求 `/x/web-interface/view` 回 HTTP 412；`/x/web-interface/wbi/view` 與 `/x/player/pagelist` 回 200（2026-09-15）。`wbi/view?bvid=<bvid>` 不帶 `wts`、`w_rid` 也回 200（舊版從沒簽過）；帶事實 F21 的瀏覽器 header 與指紋 cookie，2026-11-19 匿名打 `BV1SQ4y1J7AA` 回 `code: 0`，`data` 有 `pubdate`（unix 秒）、`desc`（簡介）、`stat`（`view`、`like`、`reply`、`favorite`、`coin`、`share`、`danmaku`）、`pages`、`videos`，沒有專輯。出處：`legacy:lib/data/sources/bilibili_source.dart:77-83`；M1 票 17 的實測（curl）與錄製（`app/plugins/bilibili/fixtures/trackInfo/multi-part-video.json`）。可信度：`view` 的 412 是舊版程式碼；`wbi/view` 2026-11-19 實測。
- **F2** 風控碼 `-352`、`-412`、`-509`、`-799` 與 HTTP 412、429 要當限流退避，換 buvid 指紋救不回來。節流針對匿名身分：2026-09-22 同時間窗匿名 23/40 被擋、帶登入 0/40；`curl`、`okhttp` 這類 UA 必被擋。出處：`legacy:lib/data/sources/bilibili_source.dart:923-940`、`legacy:lib/data/sources/bilibili_exception.dart:15-24`。可信度：舊版程式碼。
- **F3** 認證失敗是 HTTP 200 加 JSON `code: -101/-111`，不是 401；cookie 刷新用 RSA-OAEP，刷新後仍 `-101` 才是憑證真的失效；QR 輪詢回 `86038` 表示過期。出處：`legacy:lib/services/account/bilibili_auth_interceptor.dart:10-14,78`。可信度：舊版程式碼。
- **F4** 媒體與圖片 CDN 要 Referer（不帶結尾斜線）加瀏覽器的 User-Agent（事實 F22，舊版的媒體請求也一律帶瀏覽器 UA）；API 要 Referer（帶斜線）加 Origin；媒體請求不帶憑證。出處：`legacy:lib/data/sources/source_http_policy.dart:8-10,45,73-84,100-104`；M0 票 11 的實測（事實 F22）。可信度：舊版程式碼，媒體 header 的部分 2026-11-12 實測。
- **F5** 串流網址的有效期寫在 `deadline` 參數（unix 秒），實測約 7178 秒；要讀參數，不要寫死。出處：`legacy:lib/data/sources/bilibili_source.dart:429-445`。可信度：舊版程式碼。
- **F6** `/x/player/playurl` 的 `fnval=16` 回 DASH 音訊軌（m4a/AAC），`fnval=0` 回 FLV；點播沒有 HLS。Apple 平台的 AVPlayer 不播 FLV。出處：`legacy:lib/data/sources/bilibili_source.dart:297-426`。可信度：舊版程式碼。
- **F7** 直播：mpv 開流後約 50 秒內位置與時長都是 0；Apple 平台要改用 h5 的 HLS（aac）。出處：`legacy:lib/services/audio/media_kit_audio_service.dart:555-565`（Windows，舊版程式碼）；`archive:docs/adr/0036` §決定 7（Apple，上一版文件【待重驗】）。
- **F20** 匿名影片搜尋：`GET https://api.bilibili.com/x/web-interface/search/type?search_type=video&page=1&keyword=<關鍵字>`，帶瀏覽器 UA、`Referer: https://search.bilibili.com/`、`Origin: https://search.bilibili.com`，以及本地亂數產生的指紋 cookie（`buvid3=<8-4-4-4-12 大寫十六進位>infoc; buvid4=…; b_nut=<unix 秒>; _uuid=<同 buvid3>; buvid_fp=<同 buvid3>`），回 HTTP 200、JSON `code: 0`。結果在 `data.result`，每筆有 `bvid`、`title`（關鍵字以 `<em class="keyword">` 標出，含 `&amp;` 這類 HTML 實體）、`author`、`duration`（`m:ss` 或 `h:mm:ss` 字串）；舊版把沒有 `data.result` 當成零筆。不用 WBI 簽名。出處：`legacy:lib/data/sources/bilibili_source.dart:86,90-108,476-516`、`legacy:lib/data/sources/source_http_policy.dart:21-27,138-152`；M0 票 08 的 bilibili 插件（`app/plugins/bilibili/src/index.ts`）在 macOS、iOS 模擬器、Android 模擬器、Windows 各匿名搜尋一次都拿到結果。可信度：舊版程式碼，2026-11-12 四平台實跑。
- **F21** 匿名解析串流（點播）：先 `GET https://api.bilibili.com/x/player/pagelist?bvid=<bvid>` 取分 P 清單（`data` 是陣列，每筆有 `cid` 與從 1 起算的 `page`），再 `GET https://api.bilibili.com/x/player/playurl?bvid=<bvid>&cid=<cid>&fnval=16`（事實 F6）。兩支都不用 WBI 簽名，帶瀏覽器 UA、`Referer: https://www.bilibili.com/`、`Origin: https://www.bilibili.com`（事實 F4）與事實 F20 的指紋 cookie，回 HTTP 200、JSON `code: 0`。音訊軌在 `data.dash.audio`，每筆有 `baseUrl`（與 `base_url` 相同）、`bandwidth`（bit/s）、`codecs`；2026-11-12 匿名拿到兩條 `mp4a.40.2`（`bandwidth` 68646 與 134695），網址在 `upos-hz-mirrorakam.akamaized.net`、副檔名 `.m4s`，query 帶 `deadline` 與簽名參數 `upsig`。`BV1xx411c7mD`（av170001）的 pagelist 現在只有一個分 P。錯誤代碼舊版的分類：`-404`、`-503`、`62002` 是不可用，`-403`、`62012` 是沒有權限，`-10403` 是地區限制。出處：`legacy:lib/data/sources/bilibili_source.dart:327-376,649-672`、`legacy:lib/data/sources/bilibili_exception.dart:43-50`；M0 票 10 的錄製（`app/plugins/bilibili/fixtures/resolveStream/first-part.json`）。可信度：端點與回應 2026-11-12 匿名實測；錯誤代碼是舊版程式碼，沒有實測。
- **F22** 部分串流網址會對播放器自己的 User-Agent 回 HTTP 403：2026-11-12 匿名解析 `BV14gQeBNEix`，最高頻寬音訊軌的主網址（`upos-hz-mirrorakam.akamaized.net`）與 `backupUrl`（`upos-sz-mirrorcosov.bilivideo.com`）帶 Referer 時，User-Agent 是 ExoPlayer 的（`…ExoPlayerLib/1.4.1`）或 AVPlayer 的（`AppleCoreMedia/…`）都回 403，瀏覽器的回 206；`bilivideo.com` 那台不帶 Referer 也是 403，akamai 那台不帶 Referer 仍回 206。其他影片（`BV1xx411c7mD`、`BV1DXYCzrENa`）的 akamai 網址對 AppleCoreMedia 與不帶 Referer 都回 206，所以會不會擋看網址，播放時是偶發的：同一天 iOS 模擬器與 Android 模擬器各有一次第一首播放失敗（AVPlayer `-1102`、ExoPlayer `Response code: 403`），macOS 與重試時正常。B 站 CDN 回 `Content-Type: video/mp4`、`Accept-Ranges: bytes`，Range 請求回 206（事實 M11）。出處：`scripts/experiments/bilibili-cdn-headers/`（`probe.sh`、`hosts.sh`）；M0 票 11 的 Comments。可信度：2026-11-12 匿名實測。
- **F23** 搜尋結果的封面 `pic` 是 `//i0.hdslb.com/bfs/archive/…` 這類省略協定的網址；`https://` 加上去可直接載入，不帶 Referer、用 curl 的 User-Agent 也回 200（和事實 F4 對圖片 CDN 的說法不同，至少封面不用）。原圖很大：2026-11-17 匿名搜尋「lemon」的 20 張平均 444 KB、中位數 195 KB、最大 2.1 MB。網址後加 `@<寬>w_<高>h_1c.webp` 會由圖床裁成那個大小的 webp：同一張 2.1 MB 的 png 加 `@96w_96h_1c.webp` 是 2 KB，一張 1.1 MB 的 jpg 加 `@160w_160h_1c.webp` 是 6 KB。加 `@720w_720h_1c.webp` 的大圖約 30–40 KB（2026-11-19 三張實測：25、35、23 KB）；同一張加 `@1080w_1080h_1c.webp` 時，原圖高 720 的那張回的大小和 720 相同，圖床不放大。出處：M1 票 06 的實測（curl HEAD，2026-11-17）；M1 票 16 的實測（curl，2026-11-19）。可信度：實測。
- **F24** B 站 playurl（`fnval=16`）的每條 DASH 音訊軌都給 `SegmentBase`（`Initialization`、`indexRange`，例如 `0-836`、`837-9432`）與同義的 `segment_base`（`initialization`、`index_range`）；音訊軌是單檔 fragmented MP4：ftyp、moov（mvhd 與 mehd 寫著長度、mdhd 的 duration 是 0）、一個涵蓋全檔的 sidx、每段約 5 秒（48 kHz 的 240640 ticks）的 moof＋mdat，sidx 的大小加總剛好到檔尾，時間軸連續。媒體 CDN（`upos-hz-mirrorakam.akamaized.net`）偶爾會把一個開頭到結尾的 Range 回應中途關掉：同一個 3:08:28 曲目的網址，一次 curl 收到 25,095,547 位元組就斷（共 225,319,313），另一次 944 秒整條傳完（2026-12-29 起不再給整條，見事實 F30）。出處：`scripts/experiments/bilibili-m4s-duration/probe.py`；M1 票 06b 的 Comments；`app/plugins/bilibili/fixtures/resolveStream/first-part.json`。可信度：2026-11-18 匿名實測（斷線的頻率沒量）。
- **F25** B 站串流從音訊後端開始載入到出聲，一般不到 1 秒：2026-11-18 三到四平台量了兩輪（票 11 的 3:11:49 與 34:06、票 12 的 14:23:26、34:06 與換曲時沒預載的開頭），最慢 865 ms（Android，長片），出聲後 20 秒內緩衝最久 95 ms。慢不慢看 CDN，和長度關係不大；例外是 Apple 平台直接播單檔時要先掃過幾乎整個檔（事實 M16），包成 HLS 後（ADR 0040）只看過一次約 8 秒。出處：`docs/research/start-time-2026-11-18.md`、`docs/research/next-time-2026-11-18.md`（量法、各平台數字）。可信度：2026-11-18 實測，每平台一到兩次樣本；Windows 只有票 11 那一次。
- **F26** B 站匿名影片搜尋（事實 F20）的排序與分頁：網址多帶 `order=<排序>` 與 `page=<頁碼，從 1 起>`。`order` 是 `totalrank`（綜合）、`click`（最多播放）、`pubdate`（最新發布），舊版的搜尋排序就是這三個值，預設 `totalrank`。回應 `data.numPages` 是總頁數（數字，「lemon」是 50），`data.result` 每頁 20 筆，每筆的 `play` 是播放數（JSON 整數，沒有負數或字串）。2026-11-19 匿名各打一次「lemon」：`order=click` 的 20 筆 `play` 由大到小（24825852 到 6299783）；`order=pubdate` 第一頁的 `play` 很小（0 到 4683），沒有驗證發布時間確實由新到舊（回應裡沒有發布時間欄位被保留）；`order=totalrank&page=2` 回另外 20 筆。沒量過超過 `numPages` 的頁碼回什麼，也沒量過 `numPages` 的上限；舊版讀的是 `numResults`（總筆數），沒用 `numPages`。出處：`legacy:lib/data/sources/bilibili_source.dart:149-160,476-520`；M1 票 14 的錄製（`app/plugins/bilibili/fixtures/search/lemon.json`、`lemon-view-count.json`、`lemon-date.json`、`lemon-page-2.json`）。可信度：`order` 的值是舊版程式碼，四個值與回應欄位 2026-11-19 實測（最多播放的排序、`numPages`、`play` 的型別）；最新發布的排序只確認請求被接受、回 `code: 0`。
- **F27** B 站匿名批次查影片資訊：`GET https://api.bilibili.com/x/v3/fav/resource/infos?resources=<aid>:2,<aid>:2,...&platform=web`（帶事實 F21 的瀏覽器 header 與指紋 cookie）回 200、`code: 0`，`data` 是陣列，每筆有 `bvid`、`page`（分 P 數）、`duration`（全部分 P 加總的秒數）等。2026-11-19 一次 20 支（搜「合集 分P」的第一頁）全部回來，例如 `BV1SQ4y1J7AA` 的 `page` 是 51、`duration` 是 13596，和 pagelist 51 筆 `duration` 加總 13596 相同。同一天匿名搜尋 `search/type` 的結果每筆沒有分 P 數（沒有 `videos`、`page` 欄位；`episode_count_text` 是空字串）。pagelist（`/x/player/pagelist?bvid=`，事實 F1）每筆另有 `part`（分 P 標題）、`duration`（秒）。舊版的 `pageCount` 只從收藏夾列表（`fav/resource/list` 的 `page`）來，搜尋沒有（`legacy:lib/data/sources/bilibili_source.dart:577-587`）。沒量過一次最多能查幾支、限流門檻。出處：M1 票 15 的實測（curl，2026-11-19）與錄製的 fixture（`app/plugins/bilibili/fixtures/search/lemon.json` 的 infos 請求、`app/plugins/bilibili/fixtures/listParts/multi-part.json`）。可信度：實測。
- **F28** B 站匿名排行榜：`GET https://api.bilibili.com/x/web-interface/ranking/v2?rid=1003&type=all`（帶事實 F21 的瀏覽器 header 與指紋 cookie，不簽 WBI）回 200、`code: 0`，`data.list` 是 100 筆、依名次排，`data.note` 是一句說明（「根据稿件内容质量、近期的数据综合展示，动态更新」）。每筆有 `bvid`、`title`（純文字，不像搜尋結果用 `<em>` 標關鍵字；看到的 `&` 是字面上的）、`owner.name`、`duration`（秒，整數）、`videos`（分 P 數，同 wbi/view 的 `videos`）、`pic`（`http://` 開頭的原圖，事實 F23 的縮圖參數可用）、`stat.view`（播放數）。`rid=1003` 是舊版用的「音樂區」：2026-11-20 那份 100 筆裡 82 筆的 `pid_name_v2` 是「音乐」，其餘是音 MAD、音樂綜合這類分到別區的音樂影片。沒量過 `videos` 和 pagelist 筆數是否一定相同、多久更新一次、限流門檻（舊版註記 2026-09-15 一分鐘內打十幾次就開始回 `-352`）。出處：`legacy:lib/data/sources/bilibili_source.dart:860-915`；M1 票 18 的實測（curl，2026-11-20）與錄製（`app/plugins/bilibili/fixtures/charts/music.json`）。可信度：端點與欄位 2026-11-20 匿名實測兩次；`rid=1003` 對到網頁的音樂排行是舊版程式碼的註解。
- **F46** B 站每週的音樂熱榜，匿名、帶瀏覽器的 User-Agent 與 Referer，不簽 WBI、不帶 cookie。`GET https://api.bilibili.com/x/copyright-music-publicity/toplist/all_period?list_type=1` 給每一期：`data.list` 以年份為鍵，每筆有 `ID` 與 `priod`（第幾期，原文就這樣拼）。`GET https://api.bilibili.com/x/copyright-music-publicity/toplist/music_list?list_id=<ID>` 給那一期的 20 首，依 `rank` 排。每首有歌名 `music_title`，和音源挑的那支影片：`creation_bvid`、`creation_title`、`creation_nickname`、`creation_duration`（秒）、`creation_cover`（`http://` 開頭）、`creation_play`。第 237 期 20 首都有 `creation_bvid`、沒有重複，13 首沒有 `mv_bvid`。沒量過限流門檻。出處：票 086 的實測，fixture 在 `app/plugins/bilibili/fixtures/charts/weekly-hot.json`；欄位說明見 <https://github.com/pskdje/bilibili-API-collect/blob/main/docs/audio/rank.md>。可信度：2026-12-30 各問一次，一個網路位置、一期。
- **F29** 充電專屬的影片（付費支持 UP 主才看得到完整版），匿名打 playurl（事實 F21，`fnval=16`）照樣回 200、`code: 0`，但沒有 `dash`，只有 `durl`：一段 MP4，`length`（毫秒）比 `timelength`（全片）短。2026-12-27 匿名查一支 4:41 的影片：`length` 94993、`timelength` 280984、`format` 是 `mp4`；同一支在 `wbi/view` 的 `is_upower_exclusive`、`is_upower_preview` 都是 true，`is_upower_play` 是 false。只查過一支；有沒有完全不給試看的、付費後的回應長怎樣，都沒查。出處：匿名實測。
- **F30** B 站的媒體 CDN 限制一次能要的範圍：`upos-hz-mirrorakam.akamaized.net` 對沒有 `Range` 或沒寫結尾的請求回 403，1.6 MB 的檔也是；166 MB 的檔一次要 60 MiB 給、61 MiB 不給。`upos-sz-mirrorcosov.bilivideo.com` 沒寫結尾照給，沒有 `Range` 回 567。App 每次最多要 8 MiB。沒驗過：Akamai 對「結尾超過檔尾」的請求給不給。出處：`docs/evidence/044/cdn-range.txt`。可信度：2026-12-29 匿名實測。
- **F31** B 站 playurl 的 `baseUrl`、`backupUrl` 會落在好幾家的主機。同一條音訊軌的主網址常派給 P2P 節點（PCDN），備用的才是一般鏡像；P2P 節點用非 443 的連接埠，`upos-*302*` 這種主機用 302 轉到別的網域。插件宣告的 `mediaDomains` 與來源：

  | 宣告 | 是什麼 | 來源 | 我們實際連過 |
  | --- | --- | --- | --- |
  | `*.bilivideo.com` | 一般鏡像 `upos-*`、自建節點 `cn-*`、`*-gotcha*` | fixture `resolveStream/first-part.json`、事實 F22、F30、`docs/evidence/044/cdn-range.txt`；外部清單 [1] | 有 |
  | `upos-hz-mirrorakam.akamaized.net` | Akamai（海外） | 同一份 fixture、事實 F21、F22、F30、044；[1] | 有 |
  | `upos-bstar1-mirrorakam.akamaized.net` | Akamai（東南亞） | [1] | 沒有 |
  | `*.mcdn.bilivideo.cn` | PCDN，看過埠 8082 | 舊的重寫版（tag `archive/trellis-rewrite-20261106`）的 `redaction_lists.dart` 與 bilibili 插件筆記；[2] | 沒有 |
  | `*.edge.mountaintoys.cn` | PCDN，看過埠 4483 | [2]、[3] | 沒有 |
  | `*.nexusedgeio.com` | `upos-sz-302ppio.bilivideo.com` 轉過去的 PCDN，看過埠 35672 | [4]，只有這一個公開實例（完整的 https 網址）；沒有資料說整個網域只給 B 站用 | 沒有 |

  兩個 PCDN 網域只宣告看過實例的那一層，不含同網域的其他子網域。沒列進去、看過有人提的：`*.szbdyd.com`（說已少見）、`*.ahdohpiechei.com`（只在分類清單裡，沒有完整網址）、`*.bilivideo.net`（[2] 的維護者說沒看過）、`*.smtcdns.net`（只有一篇部落格）、直接寫 IP 的（[5] 說是 App 端沒要 https 時才給）。`akamaized.net` 是大家共用的 CDN，只列得到的那兩台。

  舊版 App（`lib/`）沒有媒體主機的清單，不限制網域。漏列時：有別的網址就用別的，都沒有那首就跳過；log 有 `dropped a media URL on <主機>` 或 `Blocked <主機>`。可信度：前兩列實測，其餘是外部來源（2026-12-30 查）。

  1. <https://github.com/WhiteSevs/TamperMonkeyScript>，`BilibiliCDNServerList.ts`
  2. <https://github.com/SukkaW/Make-Bilibili-Great-Than-Ever-Before/issues/26>
  3. <https://github.com/z-mio/ParseHub/pull/212>
  4. <https://linux.do/t/topic/642419?page=3>
  5. <https://github.com/the1812/Bilibili-Evolved/issues/3234>

- **F41** B 站沒有合適的公開推薦歌單（2026-12-30 查）。看過的兩個來源，匿名各問一次都回 200、`code: 0`：
  - 音頻區的熱門歌單 `GET https://www.bilibili.com/audio/music-service-c/web/menu/hit?pn=1&ps=6`：總共 11 張，看到的 6 張建於 2017–2018 年，`snum`（首數）全是 0。裡面的歌是音頻稿件（au 號），不是影片；新版的曲目 id 是 bvid，播不了 [1]。
  - 音樂熱榜 `GET https://api.bilibili.com/x/copyright-music-publicity/toplist/all_period?list_type=1`：每週一期，還在更新（最新第 237 期，2026-12-25），文件說每首附關聯影片的 bvid [2]。它是榜，不是歌單；之後要第二張榜時可以用，每期內容的端點沒有試。

  別人的公開收藏夾讀得到，但沒找到列出「推薦收藏夾」的端點。出處：匿名實測；[1] <https://github.com/pskdje/bilibili-API-collect/blob/main/docs/audio/music_list.md>，[2] 同 repo 的 `docs/audio/rank.md`。可信度：端點與數字是實測，一個網路位置；欄位的意思是外部文件。

### YouTube

- **F8** YouTube 不登入、不帶 PO token 時各 client 給什麼（2026-12-30）：IOS_PRODUCER 給整首的明文網址，AAC 是 itag 140（約 130 kbps）；VISIONOS 也給，但有時回 `LOGIN_REQUIRED` 要求驗證，實播約 60 秒 CDN 回 403；ANDROID_VR 只給開頭，中段與結尾 403；IOS 只列格式、沒有網址（剩 SABR）。client 每隔幾個月會變。出處：`docs/evidence/079/README.md`。可信度：2026-12-30 匿名實測，一個網路位置。
- **F9** 帶登入的 InnerTube `/player` 要用 WEB client，並帶 Origin 與 Referer 才通過 SAPISIDHASH 驗證；必要的 cookie 是 `SAPISID`、`__Secure-1PSID`、`__Secure-3PSID`。出處：`legacy:lib/data/sources/youtube_source.dart:60-70,407-410`。可信度：舊版程式碼。
- **F10** 每種串流類型先匿名試，失敗再帶登入重試同一類型；先把所有類型都匿名試完，會拿到含影像、位元率 3–5 倍的串流。出處：`legacy:lib/data/sources/youtube_source.dart:338-352`。可信度：舊版程式碼。 新版只用 IOS_PRODUCER 匿名解析，不走這個順序。
- **F11** googlevideo 網址的有效期是 21,540 秒，約 6 小時（2026-12-30 實測，`docs/evidence/079/README.md`；舊版寫約 1 小時）；libmpv 分段請求之間連線閒置會被 CDN 切斷（WSAECONNRESET）。出處：`legacy:lib/data/sources/youtube_source.dart:52-54`、`legacy:lib/services/audio/media_kit_audio_service.dart:195-232`。可信度：舊版程式碼。
- **F12**【待重驗】Google 擋嵌入式 WebView 登入：Android 要從 UA 拿掉 `; wv`，iOS 的 WKWebView 要補成 Safari 形狀的 UA；Windows WebView2 的預設 UA 可以登入。登入完成看 cookie，不看網址；登出要清掉 WebView 的全部 cookie（Google 會寫地區網域與 CHIPS 分區 cookie）。出處：archive 的 `r1-youtube-login.md`、`archive:docs/adr/0029` §決定 9、11、`archive:docs/adr/0037` §決定 11。可信度：上一版文件。
- **F13**【待重驗】Windows 的 WebView 登入偶爾卡在 `accounts.youtube.com/accounts/SetSID` 或程序消失，原因不明，重開 App 再登入就好。出處：archive 的 `r1-youtube-login.md`〈Windows 跳轉時的偶發失敗〉。可信度：上一版文件。
- **F34** 不帶 visitorData，IOS_PRODUCER 的 `player`、WEB 的 `search`、`next`、`browse`、WEB_REMIX 的 `browse` 都回 200，沒有要求驗證。 出處：[`docs/evidence/080/facts-draft.md`](../evidence/080/facts-draft.md)。可信度：2026-12-30 匿名實測，一個網路位置。
- **F35** 搜尋的「最新發布」排序沒有用了：`params=CAISAhAB` 回來的前幾名和綜合排序一樣，不是照日期。「最多播放」`CAMSAhAB` 有用，但會混進別的歌（搜 Rick Astley，第一名是 a-ha）。 出處：[`docs/evidence/080/facts-draft.md`](../evidence/080/facts-draft.md)。可信度：2026-12-30 匿名實測，一個網路位置。
- **F36** 搜尋沒有頁碼：下一頁的權杖在 `continuationItemRenderer`，第一頁在 `contents.twoColumnSearchResultsRenderer…`，之後的在 `onResponseReceivedCommands[].appendContinuationItemsAction`。每頁約 20 首。 出處：[`docs/evidence/080/facts-draft.md`](../evidence/080/facts-draft.md)。可信度：2026-12-30 匿名實測，一個網路位置。
- **F37** 不能看的影片，IOS_PRODUCER 回什麼：
 出處：[`docs/evidence/080/facts-draft.md`](../evidence/080/facts-draft.md)。可信度：2026-12-30 匿名實測，一個網路位置。
  | 影片 | status | reason | 其他 |
  | --- | --- | --- | --- |
  | 直播中 | `UNPLAYABLE` | This live stream recording is not available. | `videoDetails.isLiveContent: true`，沒有 `isLive` |
  | 不存在 | `ERROR` | This video is unavailable | 沒有 `videoDetails` |

  要求驗證是 `LOGIN_REQUIRED`「Sign in to confirm you’re not a bot」（票 079，VISIONOS）。私人、地區、會員、年齡限制沒有錄到真的回應；字眼參考 yt-dlp `_video.py`，它另外認 `errorScreen.playerCaptchaViewModel`（要求驗證）與「try again later」（這個 session 被限流）。
- **F38** 曲目資訊用 WEB 的 `next`：播放數 `originalViewCount` 與點讚數 `likeCountIfIndifferentNumber` 是完整的數字；評論數只有「2.4M」這種約略的；日期只有日（`Oct 24, 2009`），沒有時間。 出處：[`docs/evidence/080/facts-draft.md`](../evidence/080/facts-draft.md)。可信度：2026-12-30 匿名實測，一個網路位置。
- **F39** `FEmusic_charts` 的影片榜那一排有三張清單；第一張 `VLPL` 開頭的是每日的音樂影片榜，用 WEB 的 `browse` 打開有 100 首（`lockupViewModel`）。前 12 首的 `hq720.jpg` 都在。 出處：[`docs/evidence/080/facts-draft.md`](../evidence/080/facts-draft.md)。可信度：2026-12-30 匿名實測，一個網路位置。
- **F40** 封面 `i.ytimg.com/vi/<id>/mqdefault.jpg` 是 320×180、`hq720.jpg` 是 1280×720，不必帶回應裡的 `sqp`、`rs` 參數。太舊的影片沒有 `hq720`。 出處：[`docs/evidence/080/facts-draft.md`](../evidence/080/facts-draft.md)。可信度：2026-12-30 匿名實測，一個網路位置。

- **F42** YouTube Music 首頁 `FEmusic_home`（WEB_REMIX 的 `browse`，匿名）回一排 20 首歌與一排歌單（`musicTwoRowItemRenderer`）。那一排每次請求可能不同，2026-12-30 看過三次：
  - 6 張使用者建的，id 是 `VLPL…`，副標是「建立者 • 觀看數」。
  - 兩次各 10 張 YouTube 官方的，id 是 `VLRDCLAK…`，主題不同，副標是裡面有誰的歌。

  三次都有歌單，沒遇過真的空的；只認 `VLPL` 時後兩次會是 0 張。都沒有首數。內容隨網路位置變，看得出人在哪一帶，不能原樣放進 repo。`continuations` 的權杖放在請求內容的 `continuation` 再問一次，回的是沒有區塊的空頁；別的帶法沒試。出處：匿名實測。可信度：2026-12-30 同一天三次，一個網路位置。
- **F43** 用 WEB 的 `browse` 開公開播放清單，一頁最多 100 支。標 182 支的那張：第一頁 100，第二頁 82，沒有重複。下一頁的權杖在 `continuationItemViewModel`（搜尋的是 `continuationItemRenderer`）：滿 100 支時和影片放在同一個 `itemSectionRenderer`，沒滿時在它外面，第二頁的影片直接放在 `onResponseReceivedActions[].appendContinuationItemsAction.continuationItems`。
  - 標頭的「N videos」含看不到的影片：標 61 的給 54 支，`alerts` 寫「7 unavailable videos are hidden」；標 81 的給 78 支、寫 3 支。
  - 官方歌單（`RDCLAK…`）同一支端點也打得開，但標頭是 `playlistHeaderRenderer`，觀看數一律寫「No views」。它的下一頁會重複前面的：標 101 首的，第二頁 100 首裡 99 首是第一頁有的，去掉重複正好 101。只看過這一張。
  - 不存在的清單回 200，沒有標頭，`alerts` 是 `ERROR`「The playlist does not exist.」。
  - 沒滿一頁的清單也給下一頁的權杖，打開是推薦的架子，不是影片；要看首數夠了沒，不能只看有沒有權杖。

  出處：匿名實測，各開一次。可信度：2026-12-30，一個網路位置。

### 網易雲音樂

- **F14** 播放串流走 eapi `POST https://interface3.music.163.com/eapi/song/enhance/player/url/v1`，有效期看回應的 `expi`，是 1200 秒。匿名時免費歌給 320 kbps 的 MP3。出處：[`docs/evidence/078/facts-draft.md`](../evidence/078/facts-draft.md)。可信度：2026-12-30 匿名實測，一個網路位置。
- **F15** 要不要會員，看曲目詳情或搜尋結果的 `song.fee`：0 免費或沒有版權、1 會員、4 要買專輯（有會員也不行）、8 低音質免費。不能看串流回應或 `privilege` 的 `fee`，匿名時都是 0；`flag & 4` 也不是會員標記。`fee` 的意思照公開文件，4 沒有實測。出處：[`docs/evidence/078/facts-draft.md`](../evidence/078/facts-draft.md)。可信度：2026-12-30 匿名實測，一個網路位置。
- **F16** 匿名拿不到網址時，會員歌、`fee=8`、`fee=0` 的歌長得一樣：`code=404`、`fee=0`、`url=null`，要再查一次曲目詳情才分得出；`flag` 有 256 的沒有說原因。`fee=8` 登入後能不能播沒有驗過，提示寫要登入是照舊版 #87。出處：[`docs/evidence/078/facts-draft.md`](../evidence/078/facts-draft.md)。可信度：2026-12-30 匿名實測，一個網路位置。
- **F17** 試聽片段（`freeTrialInfo != null`）會被當成完整歌曲回傳。什麼情況下回試聽還沒遇過：2026-12-30 匿名查 5 首，不是給整首就是什麼都不給。出處：`legacy:lib/data/sources/netease_source.dart:139-150`；`docs/evidence/078/facts-draft.md`。可信度：形狀是舊版程式碼，條件未驗。
- **F18** eapi 回的串流網址是 `http://`，同一個網址改成 `https://` 也收，沒有轉址；插件自己改。出處：[`docs/evidence/078/facts-draft.md`](../evidence/078/facts-draft.md)。可信度：2026-12-30 匿名實測，一個網路位置。
- **F32** 網易雲播放網址的簽名在兩處：路徑（時間與雜湊）和參數 `vuutv`；另有參數 `cdntag`（平台與音質）。只遮路徑不夠。出處：[`docs/evidence/078/facts-draft.md`](../evidence/078/facts-draft.md)。可信度：2026-12-30 匿名實測，一個網路位置。
- **F33** 網易雲匿名的其他端點：搜尋 `POST /api/cloudsearch/pc`，每首的 `privilege` 都是同一組值，不能判斷播不播得了（只有搜尋的不行，見事實 F47）；曲目詳情 `POST /api/v3/song/detail` 有專輯與 `publishTime`（不知道時是 0），沒有播放數、按讚數、簡介；熱歌榜是歌單 3778678，`POST /api/v6/playlist/detail` 帶 `n` 就有完整曲目，一次請求就夠。封面收 https，`?param=<邊長>y<邊長>` 給那個大小的 JPEG。歌曲頁用 `https://music.163.com/song?id=<id>`。出處：[`docs/evidence/078/facts-draft.md`](../evidence/078/facts-draft.md)。可信度：2026-12-30 匿名實測，一個網路位置。
- **F19**【待重驗】QR 登入走 weapi（兩層 AES-128-CBC 加不帶 padding 的 RSA），帶固定的匿名 cookie 偽裝 Windows 客戶端；eapi、weapi 兩套加密並存；搜尋用明文 `/api/*`。出處：`docs/legacy/audit/accounts-network.md`。可信度：上一版文件。
- **F47** 網易雲的歌現在播不播得了，看曲目詳情 `POST /api/v3/song/detail` 的 `privileges[].pl`（歌單詳情帶 `n` 時也有）：大於 0 拿得到完整網址，0 拿不到。匿名對照 159 首沒有分錯，但播得了的只有 19 首、都來自熱歌榜。`song.fee` 只說得出要付什麼錢：`fee` 8 的 43 首裡 24 首播不了。播不了又不是 `fee` 1、4 的，分不出是要登入還是沒有播放權。登入後 `pl` 會不會變沒有驗。播放網址的端點 `/eapi/song/enhance/player/url/v1` 可以一次問 100 首。出處：[`docs/evidence/087/facts-draft.md`](../evidence/087/facts-draft.md)。可信度：2026-12-31 匿名實測，一個網路位置。
- **F48** YouTube Music 在有些網路位置不提供：WEB_REMIX 的 `browse` 照樣回 200，`FEmusic_charts` 只有一個 `messageRenderer`，文字是「YouTube Music isn't available in your country, but you can try the YouTube app instead」，`icon.iconType` 是 `MUSIC_UNAVAILABLE`。一般的 YouTube 不受影響：播放清單「New This Week」`OLPPnm121Qlcoo7kKykmswKG0IepmDUVpag` 給 19 支；官方 Music 頻道 `UC-9-kyTW8ZkZNDHQJ6FgpwQ` 的首頁有 52 張不同的 `RDCLAK…` 官方歌單，讀得到也播得出來，但頁上標的首數和打開後的不一樣。官方歌單的封面網址拿掉參數就是 404。各張榜的說明文字根據什麼也在出處裡。出處：[`docs/evidence/issue-80-82/facts-draft.md`](../evidence/issue-80-82/facts-draft.md)。可信度：2026-12-31 匿名各問一次，有提供與不提供的位置各一個；別的地區會不會換說法沒有看過。
- **F44** 網易雲的推薦歌單 `POST /api/personalized/playlist`（`limit=12`，匿名）回 12 張：`id`、`name`、`picUrl`、`trackCount`、`playCount`（可能是 `2.009359E+7` 這種寫法）。12 張都是 78–737 首。`limit=30` 給 30 張。歌單頁用 `https://music.163.com/playlist?id=<id>`。出處：匿名實測。可信度：2026-12-30，一個網路位置。
- **F45** 網易雲讀一般歌單，`POST /api/v6/playlist/detail` 匿名只給前 10 首的資料，帶 `n=1000` 也一樣（熱歌榜例外，見事實 F33）；`trackIds` 是全部的編號（98 首、737 首的都齊）。用編號問 `POST /api/v3/song/detail` 補齊：一次 500 個可以，約 1 MB、2.2 秒，順序照問的。
  - 下架的歌不在回應的 `songs` 裡，沒有說明：500 個編號回 449 首。少的 51 個單獨再問，回 `code: 404`、`songs` 是空的，所以不是被截斷。`trackCount` 仍把它們算進去。
  - 整批都下架時，`song/detail` 的 404 不是「沒有這張歌單」；歌單不存在是 `playlist/detail` 回 `code: 404`「歌单不存在」。

  出處：匿名實測，各問一次。可信度：2026-12-30，一個網路位置。
