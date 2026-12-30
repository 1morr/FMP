# 票 063 的證據

2026-12-30，macOS，profile 版。程式是 `7c9f35b1`（`perf_long_track.txt` 也是；升級演練 `upgrade.txt`在 `33782838`，之後資料層沒有再改；`merged`、`play`、`ring`、`upgrade` 在併完 `main` 後重跑過，`three`、`merged`、`play` 最後一次在 `a34ffa90`）。畫面是真的 App：照 `main` 組起來，真的資料庫、播放器與插件；音源的回應、封面與歌名是假的，不連音源，音訊無聲。視窗幾乎透明、不搶前景，點擊直接送進 Flutter，不動游標與鍵盤。

| 驗收例子 | 怎麼驗 | 結果 |
| --- | --- | --- |
| 播三首，最近播放由新到舊；重開還在 | `acts.txt`、`home-steps.jpg` | 過 |
| 同一首連播兩次只出現一次、在最前面 | `acts.txt`：資料庫兩筆，畫面一格 | 過 |
| 從最近播放點一首是臨時播放，佇列不動 | `acts.txt` | 過 |
| 還沒聽過歌：整段不出現、沒有空洞 | `acts.txt`、`home-steps.jpg` 左上；`home_page_test` | 過 |
| 現有版本的資料：佇列、設定、搜尋紀錄還在 | `upgrade.txt` 逐欄比對；`acts.txt` 與 `home-steps.jpg` 右下是真的 App 開那一份 | 過 |
| 封面架：箭頭翻一排、到底變淡、拖、觸控板橫掃、從側欄底下過 | **在試驗頁驗**，正式首頁這張不放封面架（大腦同意）：真的外殼加 `home_lab.dart` 裡的一頁，`acts.txt`、`shelf.jpg` | 過 |
| 聽過三首以上：音樂庫疊最近三張封面；不到三首是灰色 | `library-wide.jpg`、`home-library-small.jpg`；`empty_state_test` | 過 |
| 封面排捲走後側欄改回固定填色 | `cover_shelf_test`（改之前是紅的）、`acts.txt`、`shelf.jpg` 右下 | 過 |
| 單曲循環每圈一筆 | `acts.txt`、`queue_persistence_test` | 過 |
| 沒出聲就失敗的不算 | `acts.txt` 的 `merged`、`queue_persistence_test` | 過 |
| 等網路中不算；等到了才記，斷線重開不再記 | `waiting_test`；審查者在真的 App 上驗過等網路的那段 | 過 |
| 鍵盤走進最近播放：第一欄與最右欄的外框四邊完整（審查第 1 項） | `focus-ring.jpg`、`acts.txt` 的 `ring`；`expanding_rows_test`（改之前左緣是紅的） | 過，程式是 `b49b608a` |
| 併完 `main`（`f30f79b6`）：兩個榜、跨最近播放與兩個榜多選、右鍵對全部選到的，同一首只加一次 | `acts.txt` 的 `merged`、`merged-select.jpg`、`merged-sizes.jpg` | 過 |
| 再併一次（`a34ffa90`）：三個榜加最近播放；YouTube 的歌播過會進最近播放，重開還在 | `acts.txt` 的 `three`、`three-charts.jpg` | 過 |
| macOS、iOS、Android 的完整閘門 | `gate.txt`：兩條紅的原因都查到了，都不是 App | 見內文 |

四種尺寸、深淺色：`home-wide.jpg`、`home-library-small.jpg`、`library-wide.jpg`。分組、疏密、對齊、截斷都看過。會變化的狀態（第一次出現、換順序、灰卡片換成封面）各有一條在途中檢查的測試。

性能在 `perf.txt`。「3 小時長片」改成在音樂庫量（大腦同意，門檻不動），`perf_long_track.txt` 是證明它還擋得住的三次。

## 重跑

在 `app/`：

1. 舊資料庫：要在 schema 6 的程式上建（`f2390bca`），`OUT=<暫存目錄> flutter test ../docs/evidence/063/upgrade_1_make_old.dart`。那時的資料層和 `main` 只差 `settings_store.dart` 拆出來的一個方法，表完全一樣。
2. 演練：`IN=<放 old.sqlite 的目錄> OUT=<暫存目錄> flutter test ../docs/evidence/063/upgrade_2_rehearse.dart`。
3. 真的 App：`flutter build macos --profile -t ../docs/evidence/063/home_lab.dart --dart-define=FMP_SCRATCH_DATA=fmp-063-home`，再 `dart run tool/device_lock.dart -- python3 -B ../docs/evidence/063/acts.py <App> <輸出目錄> <old.sqlite> <段>`，段是 `three`、`merged`、`play`、`ring`、`looks`、`upgrade`、`shelf`；`ring` 與 `looks` 要接著 `play` 跑。
