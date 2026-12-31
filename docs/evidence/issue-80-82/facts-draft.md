# 事實草稿：YouTube Music 不提供的地方、官方的榜單說明

2026-12-31，全部匿名。合併時補進 `docs/research/facts-sources.md`；程式碼的註解已經寫成「事實 F48」，編號被別的分支先用掉的話要一起改（`app/plugins/youtube/src/`）。

## F48：YouTube Music 不提供的網路位置

- **每一頁都只有一句話。** WEB_REMIX 的 `browse` 照樣回 200，`FEmusic_charts` 的內容只有一個 `messageRenderer`：文字是「YouTube Music isn't available in your country, but you can try the YouTube app instead」（請求固定用英文），`icon.iconType` 是 `MUSIC_UNAVAILABLE`。插件兩個認到一個就算。`FEmusic_home` 沒有另外錄，插件用同一個判斷。
- **一般的 YouTube 不受影響**，同一個位置用 WEB 的 `browse`、IOS_PRODUCER 的 `player` 都拿得到：
  - 播放清單「New This Week」`OLPPnm121Qlcoo7kKykmswKG0IepmDUVpag`，說明是「The hottest videos of the week.」。標示 20 支、給 19 支，另寫「1 unavailable video is hidden」，沒有下一頁。有提供 YouTube Music 的位置也給 19 支。
  - 官方 Music 頻道 `UC-9-kyTW8ZkZNDHQJ6FgpwQ` 的首頁有 112 個項目：53 個是 `RDCLAK…` 的官方歌單（同一張「Christmas Hits」出現兩次，不同的是 52 張），48 個是影片，11 個是其他播放清單。路徑是 `richGridRenderer` → `richSectionRenderer` → `richShelfRenderer` → `richItemRenderer` → `lockupViewModel`。
  - 其中一張「Hits of 2026」讀得到、播得出來：`browse` 給 97 支，第一支解析出 130 kbps 的 AAC，媒體網址從不提供的位置要前 256 KiB 回 206。
- 頻道頁上官方歌單標示的首數和打開後的不一樣（同一張標 100 songs，打開是 97 videos），所以推薦歌單不給首數。
- 官方歌單的封面在 `i9.ytimg.com/s_p/<id>/`，寬 180、640、1200 三種；拿掉網址的參數就是 404。

可信度：各問一次，有提供與不提供的位置各一個。這句話在別的地區會不會換說法沒有看過。

## 榜單說明的根據

| 榜 | 根據 |
| --- | --- |
| B 站 音樂區排行榜 | 事實 F28：`data.note`「根据稿件内容质量、近期的数据综合展示，动态更新」，100 筆 |
| B 站 音樂熱榜 | 事實 F46：每期 20 首；官方頁 <https://music.bilibili.com/pc/rank> 每週一期（第 237 期是 12 月 25 日） |
| YouTube 音樂影片排行榜 | <https://support.google.com/youtube/answer/9014376>：「Top Music Video charts rank official music performance by video view count」，每日榜每天更新；事實 F39：100 首 |
| YouTube 本週新歌 | 上面的 F48。照頻道自己寫的「The hottest videos of the week.」；YouTube 沒有公布怎麼挑 |
| 網易雲三張 | `GET https://music.163.com/api/toplist`（匿名，一次給全部的榜）的 `description`，原文在下面 |

- 熱歌榜（3778678）：「云音乐热歌榜：云音乐用户一周内收听所有线上歌曲官方TOP排行榜，每日更新。」標示 200 首，App 只取前 100。
- 飆升榜（19723756）：「云音乐中每天热度上升最快的100首单曲，每日更新。」
- 新歌榜（3779629）：「云音乐新歌榜：云音乐用户一周内收听所有新歌（一月内最新发行） 官方TOP排行榜，每天更新。」100 首。
