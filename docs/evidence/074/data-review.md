# 票 074：資料檢查打回的修正

程式在 `30634628`，沒改 schema，沒加依賴。下面的測試除了另外寫的，都在 `app/test/playback/queue_persistence_test.dart`，用真的暫存 SQLite、用 trigger 注入寫入失敗；修之前 17 條是紅的。

| # | 打回的事 | 怎麼修 | 守著它的測試 |
| --- | --- | --- | --- |
| 1 | 清讀不懂的試聽資料失敗，整個佇列被清空 | `QueueStore.load` 只讀不寫；壞資料只做記號（`SavedQueue.stale`），下一次存檔整份重寫時清掉，失敗只記 log。讀試聽資料本身出錯也只丟試聽 | `failing to clear unreadable temporary data leaves the queue alone` |
| 2 | 寫入失敗後緊接著換歌，重開時佇列被清空 | `QueueSaver` 記「想要的狀態」與「資料庫裡確定的狀態」，真正寫的那一刻才比較（`QueueStore.write`），成功才更新後者 | `a failed queue write followed at once by another…`、`after a failed write, the next progress update writes what is missing…`、`queue_saver_random_test.dart` |
| 3 | 換分 P 寫失敗後，新進度寫到舊分 P | 同 2：曲目與進度是同一份狀態、同一筆交易 | `when writing the next part fails…` |
| 4 | 試聽中點佇列的歌分兩筆寫 | 寫入排在同步改動之後，一個動作的幾次改動合成一筆交易；排隊中過期的中間狀態略過 | `choosing a queue track during temporary play is one write…` |
| 5 | 試聽的和要回去的是同一首，重開後下一首從 120 秒播 | 兩處：換了要播的那一個時用 `Playback.playFromStart`，丟掉還原的位置；正在播的換了時保存器一律記 0，不拿上一首的位置 | `the temporary track is the queue track to go back to` 五條；實跑 `real_run/same_track_run.dart` 接 `same_track_restart_run.dart` |
| 6 | 負數或溢位的位置被採用；孤立鍵 | 位置要在 0 到 365 天內。試聽的超出就當讀不懂；佇列的超出只把進度當 0，佇列照開。孤立鍵與用不上的 `queueResumeBefore` 讀時忽略、下一次存檔清掉 | `a temporary position of … is unreadable`、`a queue position of … opens the queue at the start`、`left-over keys are ignored and cleared by the next save` |
| 7 | 失敗 log 含曲名與網址 | 只記型別與 SQLite 延伸錯誤碼（`describeDatabaseError`）；連續失敗只記第一次 | `a failed write is logged without what was being written` |

檢查者試過是好的、留成測試的：舊資料讀得回來（`a save of the previous version…`、`real_run/old_data_run.dart`）、`a progress update of a long queue does not rewrite its entries`（1,200 首）、`a write cut off part way leaves the previous state whole`。

`queue_saver_random_test.dart`：150 組隨機操作夾寫入失敗與重開，讀回的必須是上次確認寫好之後出現過的某個完整狀態。把保存器改成失敗也當寫好，第 17 組就紅。

## 驗過

- 快速閘門（pre-commit）；macOS `queue_test`、`parts_test`。
- 實跑（macOS，假音源）：試聽到 2:00 關掉再開（`data-restored-2m.jpg`）；第 5 條（`same-track-restored.jpg`、`same-track-next.jpg`）。

沒重跑：完整閘門、性能檢查、iOS 與 Android、舊資料的實跑（單元測試有跑）。

## 照指示不修

- 用舊版打開、寫過、再升回來會看到舊的試聽（還沒發佈過；請記進票裡）。
- 解析試聽曲目還沒出聲時，佇列的進度已記成 0（回去一律從頭）。

## 另外看到、沒動的

讀「佇列本身」時遇到暫時性錯誤（例如 `SQLITE_BUSY`），`storage.dart` 一樣會另存後清空；這條路在改這張票之前就有。

## 資料再審的兩條（`6269ce1a`）

| 打回的事 | 怎麼修 | 守著它的測試 |
| --- | --- | --- |
| 寫入進行中跳回剛寫好的位置，最後一筆不存 | 有一筆正在寫時，和那一份比，不和上一次寫完的比 | `queue_saver_test.dart`（真的 SQLite，寫入卡在半路） |
| 正常關閉沒等最後一次存檔 | 結束的監聽移到 App 根的 `ExitGuard`（沒播過、沒有後端時也在）：先釋放後端（事實 W11），再等存檔，最多 2 秒 | `audio_backend_exit_test.dart`：剛改循環就要求結束、保存一直失敗、保存很慢；實跑 `real_run/quit_run.dart` 接 `quit_restart_run.dart`（macOS） |

實跑（`f912a10c`）：改循環後立刻對該行程呼叫 `NSRunningApplication.terminate()`，App 先被問、再結束；重開後仍是列表循環（`after-quit.jpg`）。快速閘門與 macOS 的 `queue_test`、`parts_test` 在 `6269ce1a` 通過。

沒改：正常關閉只等「已經排著的」寫入；播放中還沒滿 5 秒的進度照原本的節流，不在關閉時另外補寫。

## 資料重查的兩條

| 打回的事 | 怎麼修 | 守著它的測試 |
| --- | --- | --- |
| 10 秒那筆正在寫且會失敗，期間播到 11 秒或在 10 秒暫停，沒有人補寫 | 第一次失敗時，寫的期間收到過進度就補排一次；`idle` 跟到補排的那筆做完 | `queue_saver_test.dart`：播到 11 秒、在 10 秒暫停、一直寫不進去只試兩次且 log 一行 |
| 後端 `dispose` 丟錯就直接結束，沒等存檔 | 接住、只記型別，照樣限時等存檔 | `audio_backend_exit_test.dart`：`a backend that fails to dispose…` |

## 併 main 後的完整閘門與 perf（`8a61ace9`，改上面兩條之前）

改了程式，要重跑；以下只是記下當時看到的。

- `dart run tool/check.dart --skip-windows`：只有 `integration_test android` 八支紅，訊息都是沒有開著的 Android 模擬器。開跑時有一台別人開著的，閘門跑到 Android 時它已經關了。其餘通過，含 `native tests macos`。
- `dart run tool/perf.dart`（800×600）：「佇列 1,200 首捲動」超過 16.7 ms 的格數 1（上限 0，最慢 19.1 ms），量的時候系統負載 33 到 43；這張票改過佇列清單，還沒和 main 在相同條件下對照。「連換 300 首歌」-6.1 MB，其餘通過。

## 最後一次完整閘門與 perf（`afa29e58`）

- `dart run tool/check.dart --skip-windows`：全綠（快速閘門、密鑰掃描、依賴稽核、三平台建置、`native tests macos`、macOS／iOS／Android 各八支 `integration_test`、插件打包）。Windows 跳過。
  - 跑之前開了 `Medium_Phone_API_37.0`（`emulator-5554`），每 20 秒確認一次，整段沒掉。閘門後段另有一台別的項目的模擬器在；閘門取 `flutter devices` 的第一台、log 沒記序號，Android 那八支很可能跑在 5554 上，沒有直接證據。
- `dart run tool/perf.dart`（800×600）：九項 ok。「佇列 1,200 首捲動」超過 16.7 ms 的格數 0，最慢 3.4 ms（當時負載 41）；「連換 300 首歌」-31.7 MB。
- 前一輪那一格 19.1 ms 沒有重現。原本要和 main 各量三次的比較，因此取消、沒有做。
