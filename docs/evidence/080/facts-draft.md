# 事實草稿：YouTube 的 InnerTube

給大腦併進 `docs/research/facts-sources.md`〈YouTube〉的草稿，編號由合併時給。都是 2026-12-30 匿名實測，一個網路位置，每種請求一次；沒帶 cookie 與 visitorData。

- **F?** 不帶 visitorData，IOS_PRODUCER 的 `player`、WEB 的 `search`、`next`、`browse`、WEB_REMIX 的 `browse` 都回 200，沒有要求驗證。
- **F?** 搜尋的「最新發布」排序沒有用了：`params=CAISAhAB` 回來的前幾名和綜合排序一樣，不是照日期。「最多播放」`CAMSAhAB` 有用，但會混進別的歌（搜 Rick Astley，第一名是 a-ha）。
- **F?** 搜尋沒有頁碼：下一頁的權杖在 `continuationItemRenderer`，第一頁在 `contents.twoColumnSearchResultsRenderer…`，之後的在 `onResponseReceivedCommands[].appendContinuationItemsAction`。每頁約 20 首。
- **F?** 不能看的影片，IOS_PRODUCER 回什麼：

  | 影片 | status | reason | 其他 |
  | --- | --- | --- | --- |
  | 直播中 | `UNPLAYABLE` | This live stream recording is not available. | `videoDetails.isLiveContent: true`，沒有 `isLive` |
  | 不存在 | `ERROR` | This video is unavailable | 沒有 `videoDetails` |

  要求驗證是 `LOGIN_REQUIRED`「Sign in to confirm you’re not a bot」（票 079，VISIONOS）。私人、地區、會員、年齡限制沒有錄到真的回應；字眼參考 yt-dlp `_video.py`，它另外認 `errorScreen.playerCaptchaViewModel`（要求驗證）與「try again later」（這個 session 被限流）。
- **F?** 曲目資訊用 WEB 的 `next`：播放數 `originalViewCount` 與點讚數 `likeCountIfIndifferentNumber` 是完整的數字；評論數只有「2.4M」這種約略的；日期只有日（`Oct 24, 2009`），沒有時間。
- **F?** `FEmusic_charts` 的影片榜那一排有三張清單；第一張 `VLPL` 開頭的是每日的音樂影片榜，用 WEB 的 `browse` 打開有 100 首（`lockupViewModel`）。前 12 首的 `hq720.jpg` 都在。
- **F?** 封面 `i.ytimg.com/vi/<id>/mqdefault.jpg` 是 320×180、`hq720.jpg` 是 1280×720，不必帶回應裡的 `sqp`、`rs` 參數。太舊的影片沒有 `hq720`。
