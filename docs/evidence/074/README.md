# 票 074 的證據

產品程式是 `1edcff0c`；實跑情境與它的修正在 `5ea02398`，`parts_test` 的修正在 `55a587aa`。除了最後一節，實跑用假音源（插件請求回假的回應、串流指向本機的假 CDN）配真的資料庫與音訊後端，資料在隔離目錄，跑法見各情境檔開頭。

## 改之前（`3838d074`）

| 檔 | 內容 |
| --- | --- |
| `before-queue.jpg` | 試聽時被打斷的那首：暫停圖示、進度線、`1:37 / 3:20` |
| `before-settings.jpg` | 設定最下面有「播放 › 臨時播放結束後」 |
| `old_seed_run.dart.txt` | 寫下上一版格式存檔的情境與跑法 |

## 驗收例子

| 例子 | 怎麼驗 | 看到什麼 |
| --- | --- | --- |
| 被打斷的那首和其他列一樣，按下一首從頭播 | `temporary_run.dart`（macOS、iOS） | `queue-temporary.jpg`、`ios-queue-temporary.jpg`；下一首後位置小於 5 秒 |
| 拖到被打斷的那首上面，不閃不跳，播完依序播 | 同上：放下後連看 10 次位置不變，再依序播完三首 | `dragged-above.jpg`、`ios-dragged-above.jpg`；閃的重現與修法在 `up_next_test`「dropped above」 |
| 被打斷的那首拖到最後 | 同上 | `dragged-to-end.jpg`、`ios-dragged-to-end.jpg` |
| 手機按住拖、桌面拖把手、⌥↑／⌥↓ | 同上：iOS 按住整列、macOS 把手與鍵盤 | `keyboard.jpg` |
| 點它馬上從頭播 | 同上 | 位置小於 5 秒 |
| 預載跟著換、從頭開始 | 同上：拖動後假 CDN 收到新下一首的請求；`queue_controller_test` | 通過 |
| 設定沒有那一列，「播放」整塊不出現；舊設定值打開不出錯 | 同上、`old_data_run.dart`、`settings_page_test` | `settings.jpg` |
| 試聽到 2:00 關掉再開 | `temporary_run.dart` 後接 `temporary_restart_run.dart` 第 1 次（macOS） | `restored-temporary.jpg`：停在 2:00、沒自動播放、接下來照舊 |
| 一組分 P 重開 | `temporary_restart_run.dart` 第 2 次 | `restored-part.jpg`，播完回佇列從頭播 |
| 沒有試聽時重開 | 第 3 次 | `restored-queue.jpg` |
| 佇列是空的、只有試聽的歌 | `temporary_live_run.dart` 跑兩次（真的 B 站） | `live-restored.jpg` |
| 上一版的資料加讀不懂的試聽資料 | 在 `3838d074` 跑 `old_seed_run`，再跑 `old_data_run.dart` | `old-data.jpg`：佇列、1:42、深色主題都在；log 記一筆 warning |

## 播放驗收、效能與閘門

- 23 項播放驗收（`integration_test/playback_acceptance_test.dart`）只測播放核心，沒有臨時播放，沒有一項要改。原本寫「倒退接著播」、這次改成從頭播的是：`integration_test/parts_test.dart`（回佇列那段）、`real_run/temporary_run.dart`（整支改寫）、`queue_controller_test`、`queue_persistence_test`、`up_next_test` 的相關案例。
- `dart run tool/perf.dart`（`1edcff0c`）：九項 ok；300 首記憶體成長 29.4 MB，上限 30 MB。
- 完整閘門 `dart run tool/check.dart --skip-windows`（`5ea02398`）：快速閘門、密鑰掃描、三平台建置、插件打包、macOS 與 iOS 的 `integration_test` 通過（macOS 的 `parts_test` 除外）。三處紅：
  - macOS `parts_test`：寬視窗的面板本來就開著，測試讀到回佇列前的那一格。改成等那行字出現（`55a587aa`）後通過。
  - Android 八支：模擬器沒開。以無視窗模式開 `Medium_Phone_API_37.0` 單獨跑（`parts_test` 是 `55a587aa` 的內容），八支全過，跑完關掉。
  - `native tests macos`：34 條裡 `TitleBarDoubleClickTests/testRemembersATiledWindow` 紅，單獨重跑仍紅（期望 `(0, 1440, 560, 670)`，得到 `(60, 1505, 900, 600)`）。這張票沒改 `app/macos/` 與視窗相關的程式；沒有在改之前的版本上重跑對照。
  - Windows 跳過：測試機不能用。

## 真音源的用量

搜尋兩次（第一次情境在等結果時出錯，修好重跑）、播一首。

## 第一輪審查打回的那條（`bd72d725`）

隨機開著時試聽、把歌排到最前面、再關掉隨機，佇列從第一首重來。

- 原因：`Queue.unshuffle()` 用插入那首前面最近一首原順序的歌定位；排在被打斷的歌前面時，前面沒有（或早就播完了）。
- 修法：佇列多記「排到前面的歌放在原順序哪一首之前」，存在設定表的 `playback.queueResumeBefore`（schema 不變；舊存檔沒有這筆，照原本的規則）。只有目前那首是這種歌時才留著，一播到原順序裡的歌就清掉。
- 測試：`queue_controller_test`（三種排法、游標走過幾首、連續插入、歌開播後才關）、`queue_persistence_test`（重開後才關）比對整個順序；`queue_test` 3000 組隨機操作對照簡單模型，含開關隨機與存讀。
- 實跑 `real_run/unshuffle_run.dart`（macOS，假音源）：`unshuffle-before.jpg` 是關隨機前，`unshuffle-after.jpg` 是關掉後接下來為插入的歌、第 5 到第 8 首。
- 同一個 commit：快速閘門（pre-commit）與 macOS 的 `queue_test`、`parts_test` 通過。完整閘門與性能檢查沒有重跑。
