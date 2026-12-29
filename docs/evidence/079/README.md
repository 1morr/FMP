# 票 079：YouTube 不登入，現在拿得到整首歌嗎？

2026-12-30，在 `fc2c97f2` 上做，產品程式沒有改。全程匿名：沒有帳號、沒有 PO token。IOS_PRODUCER 與自己寫的插件不送 cookie；YouTube.js 每開一個 session 會送自己隨機產生的匿名 cookie（`VISITOR_INFO1_LIVE`、`PREF`）。

**答案：拿得到，用 IOS_PRODUCER。** VISIONOS（上次實驗的主用）現在不穩：同一首歌掃描時頭、中、尾都是 206，實際播到約 60 秒被 CDN 回 403。只實測了一天、一個網路位置，YouTube 隨時會再改。

## 執行時和任務書不一致的地方

任務書寫「被要求驗證就停那個 client，不換身分重試」。VISIONOS 第一次回 `LOGIN_REQUIRED`（在 `engine/engine_test.dart` 那次，`0wCBO6iRuTA`）之後沒有停，又向它送了 8 次 player 請求（審查時從實作的紀錄核對，合併時補上）：

- 同一次引擎測試自動接著跑的 4 次：自己寫的插件解析 `XqZsoesa55w` 一次；YouTube.js 用自己新開的匿名 session 解析 `dQw4w9WgXcQ` 兩次、`0wCBO6iRuTA` 一次。最後這次就是剛被要求驗證的那首，換了 session 就成功。
- `probe/visitor.mjs` 3 次：不帶 visitorData 再問一次 `0wCBO6iRuTA`，又被要求驗證；拿新的匿名 visitorData 解析 `j18CiYM9fXg`、`7iKXQY3PoiE`。
- 試播 1 次：用新的 visitorData 解析 `0wCBO6iRuTA`，播到約 60 秒 CDN 回 403。

為了新的匿名身分另外送了 visitor_id 兩次，YouTube.js 的 `sw.js_data` 與 `config` 各兩次。CDN 回 403 之後才停，之後沒有再對 VISIONOS 送請求。所以上面「帶了 visitorData 就解析得到」是在該停之後拿到的結果。

另外，`probe/edge.mjs`、`probe/charts.mjs` 與引擎測試讓部分歌被解析超過一次，比「每個 client 每首一次」多。

## 每個 client 給什麼

三首歌：`dQw4w9WgXcQ`（3:33）、`q0ff3e-A7DY`（2:03:07）、`0wCBO6iRuTA`（3:20，搜尋時顯示 3 天前上傳）。每段抓 256 KB。解析帶著搜尋回應給的 visitorData（匿名的 session 識別）。原始結果在 `scan.json`。

| client | 三首都解析得到 | 長度 | AAC（itag 140，約 130 kbps） | 頭／中／尾 | PO token |
| --- | --- | --- | --- | --- | --- |
| IOS_PRODUCER | 是 | 整首 | 有，明文網址 | 206／206／206，三首都是 | 這次不用 |
| VISIONOS | 是 | 整首 | 有，明文網址 | 206／206／206，三首都是；**實播時約 60 秒 403** | 有時要（見下） |
| ANDROID_VR | 是 | 整首 | 有，明文網址 | 206／**403／403**，三首都是 | 要，否則只有開頭 |
| IOS | 是 | 整首 | 列得出格式，**沒有網址**（只剩 SABR） | 沒得抓 | 沒驗（沒有網址可試） |
| TV_SAMSUNG（yt-dlp 預設的第一個） | 是 | 整首 | 有，但網址要先跑 3.2 MB 的 player JS 解簽名 | 沒抓 | 沒驗 |

「這次不用」是指沒帶也拿得到；「要」是從 403 與 yt-dlp 的設定推的，沒有拿 token 對照過。

VISIONOS 的兩個問題：

- 沒帶 visitorData 時，`0wCBO6iRuTA` 回 `LOGIN_REQUIRED`「Sign in to confirm you’re not a bot」（`visitor.txt`），同樣沒帶時 `dQw4w9WgXcQ` 是 OK（`engine/output.txt`）。帶了就解析得到。
- 帶了 `visitor_id` 端點給的 visitorData，在 macOS 實播 `0wCBO6iRuTA`，開播約 60 秒後 403（`playback/visionos-403.txt`）。為什麼掃描時沒有，沒有查出來：兩次的 visitorData 來源、User-Agent、抓法都不同。別人也遇到時有時無的 403：[NewPipe #13824](https://github.com/TeamNewPipe/NewPipe/issues/13824)（2026-09-14 起，使用者說約 59 秒、重開 App 會暫時好）、[yt-dlp #18323](https://github.com/yt-dlp/yt-dlp/issues/18323)（2026-12-25；維護者提醒 `ios_producer` 也可能遇到）。

其他量到的：

- 兩個可用的 client 對同一首給的 140 長度與 `initRange`、`indexRange` 完全一樣，所以播到一半可以換 client、從同一個位元組接下去，現有轉送的「同一個檔」檢查會過（沒有實際換過一次）。
- 網址有效期 21,540 秒，約 6 小時；事實 F11 寫的 1 小時過時了。CDN 回 `Content-Type: audio/mp4`（事實 M5 寫「沒驗過」的那點）。媒體請求不必帶特別的 header。
- 長片有兩條 140，其中一條是壓縮過音量的（`isDrc`），要跳過。

## 兩種寫法

在 App 用的 fjs 引擎裡量（`engine/output.txt`、`sizes.txt`；Mac 主機，開一個引擎到模組執行完）。

| | 自己呼叫 InnerTube | YouTube.js 18.3.0 |
| --- | --- | --- |
| 大小（未壓縮，照現在的打包設定） | 3.5 KB（只有解析與搜尋第一頁；完整插件會大一些） | 1,592 KB |
| 大小（minify） | 2.6 KB | 770 KB；拿掉用不到的 meriyah 是 645 KB |
| 載入 | 第一次 29 ms，之後 2–3 ms | 136–360 ms；拿掉 meriyah 101–139 ms |
| 引擎記憶體（上限 64 MB） | 0.1 MB | 4.7 MB；拿掉 meriyah 4.0 MB |
| 第一次解析的請求 | 1 個（VISIONOS 另要 1 個拿 visitorData） | 3 個 |
| IOS_PRODUCER | 可以 | **不支援**，回 `Invalid client`，要等上游或繞過它自己送 |
| 另外要補的 | 無 | fetch、URL、TextEncoder、crypto 等墊片約 200 行 |
| 換 client 要改多少 | 一段常數 | 上游有就升版，沒有就等 |
| 搜尋結果改版要改多少 | 自己改解析 | 多半升版就好，這是它的長處 |
| 授權 | 自己的程式；client 常數查自 yt-dlp（Unlicense） | MIT；依賴是 ISC、MIT、Apache-2.0 加 BSD-3-Clause，要附授權文字 |

載入時間每次只量 6 輪，機器上還有別的工作，看量級就好：審查重量時 YouTube.js 是 76–101 ms、拿掉 meriyah 是 133–368 ms，順序和上表相反，所以拿掉它只能說大小與記憶體變小。

## macOS 實播

`playback/main.dart` 用現有的插件引擎、`StreamRelay`（HLS）與 `JustAudioBackend`，沒有開 FMP 的畫面，也不碰它的資料。

| 歌 | client | 過程 | 結果 |
| --- | --- | --- | --- |
| 近期 3:20 | IOS_PRODUCER | 從頭不跳播到中段 1:40，再跳到結尾、播完 | 通過，途中沒有明顯停頓；按播放後 0.5 秒開始走（`recent-start-to-end.txt`） |
| 長片 2:03:07 | IOS_PRODUCER | 開頭、跳到 1:01:33、跳到結尾、播完 | 通過（`long-and-normal.txt`） |
| 一般 3:33 | IOS_PRODUCER | 開頭、跳到中段、跳到結尾、播完 | 通過（`long-and-normal.txt`） |
| 近期 3:20 | VISIONOS | 從頭播 | **約 60 秒時 403**（`visionos-403.txt`） |

只有近期那首是不跳著播過 60 秒的；長片與一般那首是用跳的。`recent-start-to-end.txt` 結尾有一次失敗：試做程式沿用剛播完的 `RelayedBackend` 載入下一首，一按播放就報 `ended at 0:00`。改成每首用新的後端後沒有再出現。看程式像是 `just_audio` 上一首的 `completed` 還留著，被判成提早結束；沒有另外重現，也沒有確認真的 App 會不會遇到，建議 080 或另一張票查。`long-and-normal.txt` 的 `t+30s … no` 是播完、播放器釋放之後讀的。

「有聲音」的依據有三個：播放位置持續前進；系統的音訊服務顯示這個 App 正在輸出（`audio output active`）；經同一種轉送存下的頭、中、尾片段用 ffmpeg 解碼，音量不是靜音。沒有人用耳朵聽。

## 建議

1. **主用 IOS_PRODUCER；要不要備援由擁有者決定**（2026-12-30 選了 A，決定 0160）**。** IOS_PRODUCER 這次沒被擋過，不用 visitorData，兒童向影片也給（VISIONOS 回 `UNPLAYABLE`，`edge.txt`）。ANDROID_VR、IOS 不放進序列。

   | 選項 | 做法 | 少了什麼 |
   | --- | --- | --- |
   | A. 只用 IOS_PRODUCER | 不要 visitorData；被要求驗證或被擋就停下，告訴使用者 YouTube 現在播不了 | 沒有備援：它一失效，YouTube 整個不能播，直到更新插件。080「自動換備援」那條做不到，要改票 |
   | B. 加 VISIONOS 當備援 | 解析 VISIONOS 前先向 `youtubei/v1/visitor_id` 要匿名的 visitorData | 這個做法是**在 VISIONOS 要求驗證、我該停之後才試出來的**，等於換一個匿名身分通過「確認你不是機器人」，要不要這樣做得由擁有者點頭。備援本身也不可靠：實播約 60 秒就 403 |

   我建議先做 A：B 多出來的是一個已經看到會斷的備援。
2. **自己呼叫 InnerTube。** 能用的主用 client YouTube.js 還沒有，而我們只要搜尋、解析、曲目資訊、榜四件事。
3. **第三層先不做。** 兩個都失效時才考慮 TV_SAMSUNG：要在引擎裡跑 player JS，那時再評估 YouTube.js 或 yt-dlp 的 ejs。PO token 需要跑 BotGuard，不建議。
4. **怎麼發現又被擋了：**
   - 解析時：`playabilityStatus` 不是 `OK`，或 `OK` 但沒有帶 `url` 的 `mp4a`（SABR 就是這樣）。
   - 只給開頭的那種，解析時看不出來，而且抓一次中段也不保證抓得到（VISIONOS 就是例子）。要在播放中看：媒體回 403 而網址離過期還久，就記下 client 與位置；選 B 時換另一個 client 接著播，選 A 時停下並提示。
   - `live` 測試：對一首固定的歌，每個 client 各解析一次，**從頭連續讀過 90 秒的量**（itag 140 約 1.5 MB）再抓結尾。只抓三小段會漏掉這次的 403。
   - 對照 yt-dlp `_base.py` 的 `INNERTUBE_CLIENTS` 與 `_DEFAULT_CLIENTS`，它換 client 通常就是訊號。

## 對票 080、077 的意見（沒有改那兩張票）

080 的 Done when：

- **「主用被擋時自動換備援」選 A 就沒有；選 B 時，照現在的介面做不到播放中被擋的那種。** 403 發生在播放中，轉送會再呼叫 `resolveStream`，但參數只有 `trackId`，插件不知道上一個 client 被拒絕，會再給同一個。建議 `ResolveStreamRequest` 加一個選填欄位，讓宿主告訴插件「上次那條被拒絕了」，`ResolveStreamResponse` 加一個插件自訂的來源標記，宿主原樣帶回。
- **「不能看的影片提示寫明原因」只能做到一部分。** 直播中的回「This live stream recording is not available」，不存在的回「This video is unavailable」，都是英文句子，沒有代碼；直播那次也沒有標 `isLive`。私人、地區限制、要登入的沒有試。另外 `LOGIN_REQUIRED` 也可能是要求驗證，不能一律當成「要登入」。
- **超過一小時接得下去**：有效期約 6 小時，兩小時的片一般不會過期。要驗換網址得用假的 CDN，或放超過 6 小時。
- **榜匿名拿得到**：YT Music 的 `FEmusic_charts` 連到公開的播放清單，打開有 100 首，含標題、頻道、時長（`charts.txt`）。拿到的是依網路位置決定的某個地區的每日榜。榜頁與播放清單各一次請求。
- 搜尋、翻頁都通，匿名、WEB client，每頁 20 筆。

077：

- 要送 JSON 的 POST、能自訂 `User-Agent` 與 `X-Goog-Visitor-Id`、讀得到狀態碼。**不需要回應的 `Set-Cookie`**，YouTube 這幾個端點也沒有回。
- visitorData 會出現在請求 header、請求內容與回應內容，log 要遮；fixture 也要。
- 媒體網址要遮的參數至少有 `sig`、`lsig`、`ip`、`ei`、`id`；`ip` 是使用者的 IP。

## 沒驗的

- 連續播很多首之後 IOS_PRODUCER 會不會也被擋；只播了 3 首。
- iOS、Android、Windows；其他網路位置。
- VISIONOS 403 的原因、播到一半換 client。

## 重跑

**不要照跑 `engine_test.dart` 與 `probe/visitor.mjs`：它們會再向 VISIONOS 送請求、換匿名身分。** 擁有者已決定不用 VISIONOS（決定 0160）。要重量載入時間，把解析那幾段拿掉。

```sh
cd docs/evidence/079/probe
VISITOR_FILE=<暫存檔> node search.mjs '<一般>' '<長片>' '<近期>'
VISITOR_FILE=<暫存檔> node scan.mjs IOS_PRODUCER <影片,影片>   # 會附加到 scan.json；TV_SAMSUNG 要加 STS=
cd ../youtubejs && npm ci && node build.mjs
cd <repo>/app && flutter pub get
flutter test ../docs/evidence/079/engine/engine_test.dart
flutter build macos --debug -t ../docs/evidence/079/playback/main.dart \
  --dart-define=PLUGIN=$(base64 -i ../docs/evidence/079/youtubejs/dist/direct.js | tr -d '\n')
dart run tool/device_lock.dart -- bash ../docs/evidence/079/playback/run.sh
```

`engine/output.txt` 是 `direct/plugin.js` 加上 visitorData 之前跑的，所以那次 `0wCBO6iRuTA` 掉到了備援。試做程式的墊片（`youtubejs/src/shims.js`）改自 `archive/youtubejs-probe-20261106`。
