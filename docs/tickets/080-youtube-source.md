---
status: todo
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
- YouTube 擋掉播放方式，或要求驗證時：停下來，提示說 YouTube 現在播不了，不重試、不換身分；其他音源不受影響。
- 首頁拿得到 YouTube 的音樂榜（怎麼排在首頁由 081 做）；匿名拿不到就寫清楚，由大腦問擁有者。

## Approach
1. 寫 `youtube` 插件，能力是搜尋、解析串流、曲目資訊、排行榜；用現成函式庫還是自己呼叫 InnerTube，由 079 定。
2. 解析串流只用 079 定的那一個 client，沒有備援（[決定 0160](../decisions/0160-no-youtube-fallback.md)）；四個平台都選 AAC。
3. 錄下真的回應，去掉個人資訊當 fixture，契約測試照它跑；另留一支平常不跑的 `live` 測試，用來發現 YouTube 又改了。

## References
- 票 079 的答案與它的決定。
- `docs/research/facts-sources.md` 的 F8、F10、F11，`docs/research/facts-platforms.md` 的 M5。
- `lib/data/sources/youtube_source.dart`：舊版的搜尋、榜與錯誤分類；只當線索。
- `app/plugins/bilibili/`、`app/plugins/host.d.ts`。

## Notes
- 全程匿名。真的連線只做最少次，其餘用 fixture 與假的 CDN。
- 四個平台各播一首真的；Windows 在 `winpc`。
- 音源的標記顏色照 `DESIGN.md`：YouTube `#E8372C`，符號自繪，不用官方 logo。
- 加新依賴先問大腦。

## Evidence
