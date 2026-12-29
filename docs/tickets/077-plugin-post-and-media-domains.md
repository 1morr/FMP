---
status: todo
phase: 6
feature: 音源
needs: 075
risk: 插件的網域限制與 log 遮蔽；做錯會讓插件連到沒宣告的地方，或把簽名網址寫進 log
---
# 插件能送 POST，播放的網址也只能是宣告過的網域

現在：插件只能發 GET，播放的網址只檢查是不是 http(s)；YouTube 和網易雲的搜尋與播放都要用 POST。
做完：你用起來和現在一模一樣。後面的網易雲（078）和 YouTube（080）靠它才做得出來。

## Request
> 什麼時候真的能夠使用？其他音源什麼時候加？什麼時候能夠至少做到舊版的基礎功能，什麼時候所有功能？

> 好，都照建議

（2026-12-30。同意 YouTube 和網易雲提前，和 Phase 5 的畫面工作同時做。）

## Done when
- B 站照舊：搜尋、播放、下一首、分 P、曲目資訊、排行榜，和改之前同樣的操作得到同樣的結果。
- 插件回傳的播放網址不在它宣告的媒體網域裡時，那首當成播不了，照平常的方式提示並跳下一首，不會連過去。

## Approach
1. 宿主的網路層加 POST，帶文字內容與 header；GET 的插件不用改。
2. 插件在 manifest 宣告媒體網域，宿主解析出播放網址與備用網址時檢查，轉送跟著轉址時也檢查。
3. 插件在 manifest 宣告網址哪一段是簽名，寫 log 前先遮掉。
4. 播放網址的 header 裡有登入憑證時擋掉。

## References
- `docs/decisions/0038-*.md`：插件與宿主的介面；[決定 0145](../decisions/0145-local-relay-for-all-platforms.md)：媒體由本機轉送去抓。
- `docs/ROADMAP.md` Phase 6〈M0 留下的〉：媒體網域、網易雲的簽名在路徑裡。
- `docs/research/facts-sources.md` 的 F4、F11、F14。

## Notes
- 這是整理票：只動宿主與插件的介面，讓 078、080 接得上。網易雲要的是 form 內容，YouTube 要的是 JSON 內容；兩邊都要能自己帶 header，回應要讀得到狀態碼。YouTube 還要能自訂 `User-Agent`，不需要回應的 `Set-Cookie`（票 079）；網易雲要不要，查過再定，寫進回報。
- YouTube 的媒體主機是 `*.googlevideo.com`，網易雲是 `*.music.126.net` 這類，網域要能宣告成「這個網域和它的子網域」，不能寬到公共後綴。
- B 站的 CDN 主機很多種（含第三方 CDN），宣告前先從 fixture、證據與舊版的清單列齊；漏掉一個，那些歌就播不了。
- 媒體網址要遮的參數，YouTube 至少有 `sig`、`lsig`、`ip`（使用者的 IP）、`ei`、`id`。InnerTube 回應裡的 `visitorData` 也不能進 log 與 fixture。
- 票 075 改了 `resolveStream` 的備用網址，從它合併後的樣子接著改。
- 屬於插件的網域限制：多一個檢查者專看這一塊（`docs/WORKFLOW.md`〈誰檢查、看多深〉）。

## Evidence
