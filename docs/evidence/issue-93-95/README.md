# ISSUES 93、94、95 的證據

播放頁右上角的佇列鈕、臨時播放的「＋」與 ✓、音量滑桿，照[決定 0178](../../decisions/0178-player-page-buttons-and-volume.md)。程式碼和這份在同一個 commit。

`app-*.jpg` 是真的 App（macOS，`--fake` 假音源）。`layout-*.jpg`、`narrowest.jpg`、`midway.jpg` 是 `shots.dart` 畫的，不開 App，字型與玻璃不是真的，只看版面；每一對左邊是改之前、右邊是改之後（`layout-390.jpg` 左兩張是改之前）。

| 要做到的 | 怎麼驗 | 結果 |
| --- | --- | --- |
| 93：佇列鈕是圓的圖示，和 ✓、⋯ 一樣大（滑鼠 34、觸控 44），圖示同播放列 | `player_page_test`（Mac 與平板）；`layout-*.jpg`，下面兩列是關著 | 過 |
| 93：螢幕閱讀器讀得出「佇列」與開關；Tab 選得到、Enter 開關、焦點留在鈕上 | `player_page_test` | 過 |
| 94：加了再按就拿掉、變回「＋」，正在播的不中斷、臨時播放照舊、播完回到原本那首 | `queue_controller_test`；App 裡右側面板與播放頁各按一輪（`app-94.jpg`） | 過 |
| 94：佇列原本就有的同一首、之後從別處加的同一首都不動 | `queue_controller_test` | 過 |
| 94：那一筆被移除、搬走（也在隨機時）、已經播到、連按五下、佇列是空的、換另一首臨時播放 | `queue_controller_test` | 過 |
| 94：重開 App 後還拿得掉 | `queue_persistence_test`（真的資料庫檔關掉再開） | 過 |
| 95：滑桿在喇叭左邊，不蓋曲名、音源與進度條 | `player_page_test`（600、720 寬）、`volume_button_test`；`app-93-95.jpg`、`app-720.jpg`、`app-2560.jpg` | 過 |
| 95：從喇叭慢慢移到滑桿最左邊不收；滾輪、鍵盤、靜音、拖動照舊 | `volume_button_test`；App 裡每種大小、深淺色各移一次、按一次 | 過 |
| 95：最窄的雙欄（600）加很長的音源名稱 | `narrowest.jpg` | 過 |
| 95：淡入 160 毫秒並往左移 6；減少動態效果時只淡入淡出 | `volume_button_test`；途中 `midway.jpg` | 過 |
| 底部播放列的音量浮層、多選動作列讓位 | 播放列還是原本那個浮層，動作列只看播放列、不看播放頁，程式沒動；`home_page_test`、`search_page_test`、`now_playing_test`、`transport_seek_test` | 過 |

先紅後綠：`player_page_test` 新的七條有六條在舊程式上紅，720 寬那條在舊程式上也過（測試的曲名短，浮層沒有碰到）。`queue_controller_test`、`queue_persistence_test`、`volume_button_test` 新加的用到新的介面，舊程式編不過，沒有另外看紅。

## 自己決定的

- 佇列裡原本就有同一首時，✓ 是停用的（40% 透明，「已在佇列裡」）；自己加的 ✓ 名稱是「從佇列移除」。兩句都是既有的字，三種語言都有。
- 哪一筆是「＋」加的，記在設定表的 `queue.keptEntries`（佇列位置的編號，逗號分開）。schema 沒有動，舊資料沒有這一筆就當作沒加過。
- 滑桿的位置一直留著：音源名稱太長時平常就截短，打開時什麼都不動。滑桿長 112，窄的時候縮短，最短 56。
- 滑桿直接畫在背景上，沒有玻璃底。

## 順手修的

- 600 到約 620 寬的雙欄，控制列原本就超出左欄 10（`narrowest.jpg` 左邊的黃黑條）。左欄在這個寬度少留一點邊。
- 用鍵盤關掉右欄時，頂列整條重建、焦點不見。頂列加了 key。

## 沒驗的

- 這台螢幕不夠高，App 裡三種大小的高度都只有約 600；1280×800、2560×1440 的完整高度只有 `layout-*.jpg`。
- `app-*.jpg` 右上角有 debug 絲帶，蓋住佇列鈕一角；完整的看 `layout-*.jpg`。
- 四平台的完整閘門；Windows、Android、iPhone、iPad 的實跑；真的 VoiceOver。
- 看圖的是做的人自己，還要沒參與的人看一次。

## 合併時要改的文件

- `docs/ISSUES.md` 93–95 關閉。
- `DESIGN.md` 5.2 節「右欄用頂列右端的「歌詞｜佇列」切換，再點一次開著的那個就收起」改成：「右欄用頂列右端的圓圖示鈕開關，和 ✓、⋯ 一樣大，圖示同播放列的佇列鈕，開著時有底色，名稱在滑鼠提示裡；歌詞做好後在旁邊加一顆」。
- `DESIGN.md` 第 8 節〈動態〉「音量浮層」那列後面加：「播放頁：淡入淡出 160ms，同時往左 6」，減少動態效果只淡入淡出。
- `DESIGN.md` 第 10 節「按了排到佇列最後、變成勾。播放頁也有。」後面加：「再按一次拿掉剛加的那一筆、變回「＋」；佇列裡原本就有同一首時，勾是停用的。」
- `DESIGN.md` 10.1 節「浮層是選單那種玻璃…」裡拿掉「（播放頁是進度條）」，後面加一條：「播放頁不浮起來：滑桿在喇叭左邊、同一列，離喇叭和音源膠囊各至少 8，長 112，左欄很窄時縮短，最短 56，沒有玻璃底。音源名稱太長就截短，讓出這塊位置。」
- `docs/ARCHITECTURE.md` 若列了存進設定表的鍵，加 `queue.keptEntries`。

## 重跑

在 `app/`：

- `dart run tool/real_run.dart -d macos --fake integration_test/real_run/player_buttons_run.dart`
- `OUT=<暫存目錄> flutter test ../docs/evidence/issue-93-95/shots.dart`
