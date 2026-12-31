# 票 086 的證據

macOS、iPhone 模擬器的截圖與 `runs.txt` 的假音源那幾段，是照審查意見改完後重跑的；真的音源與性能在 `b0a16808` 驗，沒有重跑。合併時要改的文件在 [merge-notes.md](merge-notes.md)。

`app-*.jpg`、`phone.jpg` 是真的 App（假音源，封面是色塊）；其他的圖由 `home_shots.dart` 畫出來，不開 App，字型與玻璃不是真的，只看版面。改之前的首頁是 [080 的 fake-home](../080/fake-home-1280x800.jpg) 那幾張。真的音源的截圖有真封面，不放。

| 驗收例子 | 怎麼驗 | 結果 |
| --- | --- | --- |
| 由上到下是六格捷徑、推薦歌單、排行榜、最近播放；沒有內容的不出現 | `app-home.jpg`、`phone.jpg`、`wide.jpg`、`narrow.jpg`、`small-window.jpg` | 過。「隨心聽」的位置沒有留空 |
| 今日熱門：各音源混成一份，整份播 | `runs.txt`：三個音源、100 首進佇列、第一首出聲；`chart_page_test` | 過，真的音源也是 |
| 切到 YouTube 只剩它的，重開還記得 | `app-states.jpg`；`charts_restart_run` | 過 |
| 榜卡一排，箭頭、拖動，露出下一張；滑鼠移上去才有多久前與播放鈕 | `home_page_test`、`chart_page_test` | 過（滑鼠的部分只有自動測試） |
| 封面從卡片移到標頭；100 首、換榜、播放全部、重新整理；返回停在原位 | `app-chart.jpg`（途中那一格）、`charts_run`、`chart_page_test` | 過 |
| 滑鼠停在重新整理鈕上看得到多久前 | `chart_page_test` | 過 |
| 沒有網路：榜留著、一行「沒有網路」和「重試」，恢復後自己消失 | `app-states.jpg`、`charts_run`；切回 App 的在 `charts_upkeep_test` | 過 |
| 只有一個音源連不上：寫「連不上 YouTube」，重試只重抓它；全部連不上才寫「沒有網路」 | `app-network.jpg`、`phone.jpg`、`charts_network_run`；三種語言在 `home_page_test` | 過 |
| App 進背景、首頁被別頁或播放頁蓋住時不看網路，回來馬上看一次 | `runs.txt` 的 `[network]`；`charts_upkeep_test` | 過。iPhone 的背景只有自動測試 |
| 常播的榜排進捷徑，重開還在 | `charts_run` 直接記三次再重開；按播放會記一次在 `chart_page_test` | 過 |
| 只用鍵盤由上到下；六格捷徑是一個 Tab 停點 | `app-keyboard.jpg`、`chart_page_test` 最後一條、`shortcut_grid_test` | 過 |
| 現在聽不到的歌：榜的播放全部與今日熱門都跳過 | `chart_page_test`、`netease_plugin_test` | 過。真的網易雲三張榜各 100 首，播得了的是 19、10、20 首 |
| 舊資料升得上來（schema 8 升 9） | `upgrade_rehearse.dart`，輸出在 [upgrade.txt](upgrade.txt) | 每一欄相同，舊的榜變成那個音源的第一張；升到一半失敗時什麼都沒變 |
| 性能 | [perf.txt](perf.txt) | 九項都 ok |

照審查意見改的又改壞六處（進了背景照看、被蓋住照看、只有一個連不上時不加倍、重試後間隔不歸零、有一個連不上就算沒有網路、捷徑每格都是停點），對應的測試都紅。

之前故意改壞六處（播放全部不跳過、今日熱門不跳過、捷徑看著時換位置、榜存錯張、升級對錯榜、次數多算），對應的測試都紅。

## 自己決定的

- 今日熱門每個音源先用第一張榜，用完才接它的其他榜；聽不到的不放。榜裡沒有名次的概念，列前面的數字只是順序（照樣稿）。
- 播今日熱門不記次數：它本來就固定在第一格。隨機播放算一次；暫停、繼續不算。
- 捷徑的順序在打開首頁時定下來，看著首頁播一張時不會換位置。
- 不夠六格時，榜和推薦歌單輪流補。
- 在整張榜上換榜不疊新的一頁，返回直接回首頁。
- 一排卡片一個 Tab 停點，推薦歌單那一排（087）也一起變了。捷徑最後一列比較短時，↓ 到最後一格。
- 看網路的間隔：整個沒有網路一直是 5 秒；別的音源連得到時每次加倍，最長 10 分鐘。分不分得出來靠另外看一個好的音源，所以只有一張榜發現斷網時也還是 5 秒。
- 音源的順序寫在 `bundled_plugins.dart`，篩選、榜、搜尋都照它；新的插件沒排進去會有測試擋。
- 音源名和榜名之間，碰到英文字母才空格：「網易雲熱歌榜」「YouTube 音樂影片排行榜」。

## 要知道的

- 升級來的舊榜只有 20 首，也沒記哪些要會員：打開首頁就重抓，不等一小時（`charts_test` 用真的 v8 檔升上來）。抓到之前，或沒有網路時，照樣顯示舊的 20 首與真的時間，今日熱門也還會混進會員歌。
- 認舊榜不靠新欄位：聽得到的歌現在在 `chart_entries.access` 記 `playable`，空的就是以前的版本存的。表的形狀與遷移沒有變。
- 捷徑裡的歌單，打開或播放時音源說不存在，次數就刪掉，捷徑不再有它（`playlist_page_test`）；沒有網路、壞掉、只有下一頁讀不到都不刪。推薦歌單裡還有它的話，仍可能被拿來補空格。
- 被限流、要求驗證或擋掉的音源，榜和歌單一起停 30 分鐘不自動請求（`charts_pause_test`：開首頁、每隔一下看網路、切回 App 都守，按重試不受限；自動的不守、榜另記一份、晚到的成功把暫停清掉，三種改壞都會紅）。
- 推薦歌單剛好放得下一排時，右邊不再留下一張的位置。

- 捷徑高 108 要內容寬 1100 以上，接下來那一欄開著時視窗約 1730 起；真的 App 那台螢幕只拍到 68 的，108 的在 `wide.jpg`。
- 打開 YouTube 的公開歌單而只有它連不上時，歌單頁照舊寫「沒有網路」（087 的頁面，這次沒動）。
- 手機系統字放到 1.9 倍時，榜卡上名稱兩行的歌會超出列高 8（1.6 倍沒有）。這次之前就這樣，沒有改。

## 沒驗的

- Android、Windows：完整閘門由協調者排。
- 登入後網易雲的 `pl` 會不會變。

## 重跑

在 `app/`：

- `OUT=<暫存目錄> flutter test ../docs/evidence/086/home_shots.dart`（`upgrade_rehearse.dart` 同樣跑法，目錄要先建好）
- `dart run tool/real_run.dart -d macos --fake integration_test/real_run/charts_network_run.dart`
- `dart run tool/real_run.dart -d macos --fake integration_test/real_run/charts_run.dart`，接著同樣參數跑 `charts_restart_run.dart`。`-d ios` 會挑第一台開著的模擬器，別的項目開著時會互相蓋掉。
