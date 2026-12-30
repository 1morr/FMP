---
status: accepted
decided-by: agent
ratified: yes
ticket: 079
---
# YouTube 用 IOS_PRODUCER，自己呼叫 InnerTube，不用 YouTube.js

- **用哪個 client**：IOS_PRODUCER。不登入、不要 PO token，三首都拿得到整首的 AAC 明文網址，在 macOS 播到完，兩小時的長片也是。
- **怎麼寫**：插件自己向 InnerTube 送 POST，只做搜尋、解析串流、曲目資訊、排行榜四件事。

比過的 client（票 079，2026-12-30）：

| client | 結果 |
| --- | --- |
| IOS_PRODUCER | 整首，沒被擋過 |
| VISIONOS | 解析時有時要求驗證，實播約 60 秒 403 |
| ANDROID_VR | 只給開頭 |
| IOS | 沒有可用的網址 |
| TV_SAMSUNG | 要跑 3.2 MB 的播放器程式才解得開網址，沒有往下試 |

比過的寫法：自己寫約 3.5 KB、載入幾毫秒；YouTube.js 18.3.0 縮小後 770 KB、載入約一百到幾百毫秒，而且不支援 IOS_PRODUCER。

代價：YouTube 改了搜尋結果的格式，要自己跟著改；YouTube.js 多半升版就好。只在一天、一個網路位置、macOS 上量過，別的平台由票 080 驗。被擋時怎麼辦見[決定 0160](0160-no-youtube-fallback.md)。
