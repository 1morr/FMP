# ISSUES 80、81、82 的證據

程式碼在 `db53f0f9`（80）、`f50641be`（81）、`00fda76d`（82），審查後再改了「本週新歌」的說明與兩處壞資料的處理，`app-*.jpg` 與 `languages.jpg` 是改完後的。`app-*.jpg` 是真的 App 加假的音源；`layout-*.jpg`、`hover-midway.jpg`、`languages.jpg` 是 `shots.dart` 畫出來的，不開 App，字型與玻璃不是真的，只看版面。改之前的樣子是 [086](../086/wide.jpg) 與 [087](../087/states.jpg)。查到的事實在 [facts-draft.md](facts-draft.md)。

| 要做到的 | 怎麼驗 | 結果 |
| --- | --- | --- |
| 80：不提供的地方，影片榜在首頁與捷徑不出現 | `not_here_run`（macOS、iPhone）、`chart_page_test` | 過 |
| 80：選 YouTube、打開整張榜時寫「YouTube Music 在這個地區不提供」，沒有「重試」 | 同上；手機上整句寫得下 | 過 |
| 80：不一直重抓 | `charts_test`：6 小時內不再問，重開 App 問一次，問的途中與斷網時都不冒出來 | 過 |
| 80：多一張「本週新歌」 | 插件測試；fixture 是 2026-12-31 錄的真回應，19 首 | 過 |
| 80：推薦歌單換成官方頻道列的，讀得到、播得出來 | 真的：在不提供的位置匿名讀「Hits of 2026」97 首，第一首的媒體網址回 206。App 裡：`not_here_run` 播出聲（假音源） | 過 |
| 81：同一個音源的榜排在一起，標題下有說明，卡片沒有 | `charts_test`、`chart_page_test`、`plugin_assets_test`（三種語言都要有）；`layout-*.jpg` | 過 |
| 82：「無法播放」與原因，三種語言、螢幕閱讀器 | `playlist_page_test`；滑鼠停上去在 `app-macos.jpg` 最後一張、`hover-midway.jpg` | 過 |
| 性能 | [perf.txt](perf.txt) | 九項 ok |

故意改壞七處，對應的測試都紅：一直重抓、不記住不提供、卡片照出現、給「重試」、捷徑照放、榜又交錯、滑鼠停上去沒有原因。

## 看畫面清單

看了 `layout-2560`、`1280`、`720`、`390`，深淺色都有（首頁那兩欄拉高到 1440，才看得到榜）。這是做的人自己看的，還要沒參與的人看一次。

1. 分組：同音源的榜相鄰。說明、首數與標題是一組。
2. 疏密：說明離標題 8，離首數 8；標頭高一行。
3. 對齊：說明與標題同一個左緣，手機置中。
4. 截斷：「本週新歌」的說明在 iPhone 上中文一行、英文兩行，都完整（`app-iphone.jpg`、`languages.jpg`）。手機首頁那句原本截斷，標題旁的那句話改成最多佔四分之三。
5. 多餘的字：說明與首數有時都寫「100 首」；任務書給的例子就含首數，照做。
6. 對比：說明用主要字色，標記用次要字色（測試要求 4.5 以上）。

過渡：換榜時說明淡出淡入（`hover-midway.jpg` 右邊是途中）；首頁那句話淡入淡出。第一次發現不提供時，卡片直接拿掉，和斷網時一樣。

## 自己決定的

- 「本週新歌」的 id 是 `new-this-week`。
- 多久再問：App 開著時每 6 小時最多一次，重開問一次，手機下拉也問。上次的答案存在設定表（`charts.notHere`），重開時才不會先閃一張空卡；schema 沒有動。
- 「YouTube Music」這個名字由插件在 manifest 的 `service` 宣告，Dart 沒有音源分支。說明是 `description`。兩個都是選填。
- 用既有的錯誤代碼 `unavailable_region`，`charts` 丟它就是這張榜在這裡不提供。
- 換榜按鈕留著不提供的那張，點了才看得到原因。
- 只有認出「不提供」才改用官方頻道；限流、斷網、讀不懂照舊。
- 推薦歌單不寫首數：頻道頁標的和打開後的不一樣。
- 首頁捷徑補空格時，音源仍輪流。

## 要知道的

- 頻道頁的 112 個項目裡，官方歌單是 53 個（52 張不同的），其餘是影片與別的清單。
- 「本週新歌」列前面的 1、2、3 是清單的順序；官方只說是本週熱門影片，沒說怎麼排。
- 官方歌單的封面網址帶參數，少了就 404；參數會不會過期沒有驗。
- 手機上沒有滑鼠，「無法播放」的原因只有螢幕閱讀器讀得到，整張都不能播時寫在標頭。

## 沒驗的

- 在不提供的位置真的打開 App；四平台的完整閘門；Android、Windows、iPad。
- YouTube Music 首頁在不提供的位置回什麼沒有另外錄，當成和榜頁一樣。

## 合併時要改的文件

- `docs/ISSUES.md` 80–82 關閉；`docs/research/facts-sources.md` 加事實 F48。
- 「聽不到」改「無法播放」：`DESIGN.md` 第 2 節、`GLOSSARY.md`〈存取等級〉〈今日熱門〉。
- `docs/ARCHITECTURE.md`〈快取〉的排行榜那條加上不提供的榜。

## 重跑

在 `app/`：

- `dart run tool/real_run.dart -d macos --fake integration_test/real_run/not_here_run.dart`
- `OUT=<暫存目錄> flutter test ../docs/evidence/issue-80-82/shots.dart`
