---
status: done
reviewed: 09568172
phase: 6
feature: 音源
needs: [077, 079]
---
# 搜得到、播得了 YouTube 的歌

現在：只有 B 站（和 078 做好後的網易雲）。
做完：搜尋可以選 YouTube，點一首就播，四個平台都能播完整首。

## Request
> 什麼時候真的能夠使用？其他音源什麼時候加？什麼時候能夠至少做到舊版的基礎功能，什麼時候所有功能？

> 好，都照建議

> 好，照建議

（2026-12-30。前一句同意 YouTube 和網易雲提前，和 Phase 5 的畫面工作同時做；後一句同意 YouTube 先不要備援。）

## Done when
- 搜尋頁選 YouTube，搜一首歌：結果有標題、頻道、封面、時長、播放數；往下捲會載入下一頁。
- 點一首：出聲，能拖到中間與結尾，播完接下一首；超過一小時的影片也一樣。
- 播超過一小時（網址會過期）仍然接得下去，不從頭、不跳歌。
- YouTube、網易雲、B 站的歌排在同一個佇列，輪流播，關掉重開都還在。
- 不能看的影片（私人、地區、要登入、直播中）：YouTube 有說原因就寫明，沒有就說這首不能播，照平常的方式跳下一首。
- 一條播放網址被拒：換一條接著播。同樣的網路換過一條又被拒，或 YouTube 要求驗證時：停下來，提示說 YouTube 現在播不了，不再試、不換身分；其他音源不受影響。
- 首頁拿得到 YouTube 的音樂榜（怎麼排在首頁由 081 做）；匿名拿不到就寫清楚，由大腦問擁有者。

## Approach
1. 寫 `youtube` 插件，能力是搜尋、解析串流、曲目資訊、排行榜；自己呼叫 InnerTube，不用現成函式庫（決定 0161）。
2. 解析串流只用 IOS_PRODUCER，沒有備援（[決定 0160](../decisions/0160-no-youtube-fallback.md)）；四個平台都選 AAC。
3. 錄下真的回應，去掉個人資訊當 fixture，契約測試照它跑；另留一支平常不跑的 `live` 測試，用來發現 YouTube 又改了。

## References
- [決定 0161](../decisions/0161-youtube-client-and-own-innertube.md)、[0160](../decisions/0160-no-youtube-fallback.md)，[`docs/evidence/079/README.md`](../evidence/079/README.md)。
- `docs/research/facts-sources.md` 的 F8、F10、F11，`docs/research/facts-platforms.md` 的 M5。
- `lib/data/sources/youtube_source.dart`：舊版的搜尋、榜與錯誤分類；只當線索。
- `app/plugins/bilibili/`、`app/plugins/host.d.ts`。

## Notes
- 遮蔽要宣告：`visitorData`、`X-Goog-Visitor-Id` 寫進 `redact.fields`，`sig`、`lsig`、`ip`、`ei`、`id` 寫進 `redact.mediaParams`（票 077）。
- 發現被擋：解析時 `playabilityStatus` 不是 `OK`，或沒有帶 `url` 的 AAC；播放中媒體回 403、換一條新網址又 403（同一個 IP）。`LOGIN_REQUIRED` 可能是要求驗證，不能一律當成「要登入」。
- `live` 測試對一首固定的歌解析一次，從頭連續讀過 90 秒的量（約 1.5 MB）再抓結尾：只抓三小段會漏掉播到約 60 秒才斷的那種。
- 長片有兩條 itag 140，跳過標 `isDrc` 的那條（壓縮過音量）。
- 榜用 YT Music 的 `FEmusic_charts`，匿名、100 首，依網路位置決定地區；證據、fixture 與 log 不能看得出擁有者的地區。
- 網址約 6 小時過期，「過期後接得下去」用假的 CDN 驗。
- 連續播多首會不會被擋沒有驗過：照平常聽歌的次數試，被擋就停，不換身分。
- 全程匿名。真的連線只做最少次，其餘用 fixture 與假的 CDN。
- 四個平台各播一首真的；Windows 在 `winpc`。
- 音源的標記顏色照 `DESIGN.md`：YouTube `#E8372C`，符號自繪，不用官方 logo。
- 加新依賴先問大腦。

## Evidence

- 每一條驗收、截圖與測試在 [`docs/evidence/080/`](../evidence/080/README.md)。真的 YouTube 在 macOS 匿名搜一次、翻一頁、從頭連續播過 70 秒並接下一首，沒有被要求驗證。
- 完整檢查（`e9b83739`，沒有 Windows）：macOS 與 iOS 全過；Android 紅 3 條、單元測試紅 3 條。`youtube_stream_test` 與 `queue_test` 改好測試後過；斷網測試時過時不過（`docs/ISSUES.md` 第 45 條），其中一條只紅過一次、原因沒抓到；單元測試的時限太短（第 57 條）。併入票 062 之後只補跑紅的，沒有再跑一次整個檢查。
- iOS、Android 模擬器用假音源各播過 YouTube 的歌。
- 沒驗的：Windows；手機上真的 YouTube；真的被 YouTube 擋掉、真的私人或地區限制的影片；連續播很多首。

## Review

- 第一輪打回：播放網址被拒一次就算整個 YouTube 被擋；搜尋結果有一筆壞掉整頁失敗。
- 第二輪核准 `ca4f65cd`，附兩個不擋合併的；其中 YouTube 限流的那句合併前補上，另一個記在 `docs/ISSUES.md` 第 50 條。
- 第三輪核准 `09568172`：只看補上的那一條與併進來的播放層。之後只動測試與證據。
