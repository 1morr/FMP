---
status: done
reviewed: b675872b
phase: 5
feature: 播放控制
---
# Windows 播放核心回歸（時間不前進、預載卡住、預載時崩潰）

現在：在 Windows 上一首播完接不到下一首，有些 B 站的歌播不出聲音。
做完：Windows 能搜尋、播放、自動接下一首，系統的媒體浮層有封面也控制得了。

2026-11-20 票 20（M1 驗收）插票：winpc 恢復後第一次在 Windows 跑票 11 起的程式碼（`e13a1b5c` 加票 20 的幾個 commit），閘門的 Windows integration_test 有 5 個紅，Windows 實跑一開始播放、預載下一首就崩潰。票 11 起 Windows 全部跳過（2026-11-18 擁有者定），票 10 之後就沒在 Windows 跑過播放；票 10 的閘門在 `07e78ae0` 之前的程式碼全綠。

2026-12-27 起舊的 M1 驗收（票 045）不做了，它的 Windows 補驗併進這張。

## Request

（舊流程沒有留下用戶的原話。）

> 當前Windows已經拿了回來，可以開始做。

（2026-12-29。擁有者重裝了 `winpc` 的系統。）

## Done when

- [x] 修之前的 repro 與根因寫在這張票。
- [x] 完整閘門不帶 `--skip-windows` 綠燈（Windows 八個 integration_test 都過）；winpc 偶發當掉照〈其他已知怪癖〉重跑能過不算程式問題。
- [x] Windows 實跑（真的 B 站，照 spec〈共同規則〉的聯網規則）：搜尋並播放一首、按下一首換到預載那條，讀回畫面與 log，沒有崩潰。
- [x] 23 項播放驗收（票 060）在 Windows 跑一輪，寫下結果。播放核心 2026-12-26 重寫過，下面的現象要先重跑一次，看還在不在。
- [x] 〈Notes〉的補驗清單每一項都有結果。
- [ ] 擁有者在 Windows 聽過：搜尋、播放、下一首、臨時播放一組分 P 再回到佇列；縮到最小聲音不斷，媒體浮層與媒體鍵有作用。

## Approach
1. 播完換歌：後面還有下一首時，改用 mpv 的清單位置改變當成播完，長度直接問 mpv。原本兩個事件差幾毫秒，播放層因此多跳一次，又等不到長度。
2. B 站 403：本機轉送一次最多向 CDN 要 8 MiB，分段接著要；Akamai 不收沒寫結尾或太大的 `Range`。
3. 媒體浮層沒封面：Windows 讀不了 webp，App 用封面快取取圖、轉成 PNG 交出去。
4. 裝置鎖拆成 Mac 與 `winpc` 兩把，兩邊的測試不再互等。

和原本打算不同：2026-11 的崩潰沒有再出現，也沒有找到當時的原因。

## Notes

- 舊編號：M1 票 19e
- 2026-12-29：`winpc` 重裝過系統，開發環境也重新裝好（Flutter 3.47.5 在 `C:\src\flutter`、Visual Studio Build Tools 2026、Rust 1.101.0、Git）。舊的資料、log 與 minidump 都不在了。
- 擁有者 2026-12-29 同意：在 `winpc` 上隨時可以開 App 測試，會跳視窗、搶前景、出聲都可以；擁有者說要用那台電腦就停。另外裝東西、改系統設定仍要先問。真滑鼠的兩項（播放列膠囊、標題列）擁有者 2026-12-29 同意現在就跑，只限這兩項、只點 FMP 的視窗。
- 先做一件小事（單獨一個 commit）：共用裝置鎖拆成 Mac 與 `winpc` 兩把，Windows 測試時 Mac 上的工作不用等。2026-12-29 量到有命令為了等鎖停了 16 分鐘。
- 票 074 正在改佇列與存檔（`queue_controller.dart`、`queue_saver.dart`、`queue_store.dart`），這張盡量只動 `lib/playback/backends/` 與 Windows 自己的那層。074 與 075 合併後，播放驗收在 Windows 重跑一次。
- 舊票要先讀的：`docs/development.md`〈Windows（`winpc`）〉〈實跑驅動〉〈其他已知怪癖〉（winpc 的 Dart 偶發當掉）；ARCHITECTURE〈測試策略〉；票 11、12、13、15 的 Comments（各自的「Windows 跳過」那一行）；事實 W5、W13、K26；spec〈共同規則〉
- 補驗清單（2026-11-18 起跳過的）：`persist_run` 接 `restore_run`；`refresh_run` 的 log；`next_time_run` 量切歌時間（中途按下一首 500 毫秒內、播完接下一首 300 毫秒內）；打開 `FMP_WINDOWS_SMTC` 編譯與實跑系統媒體控制；分 P；搜尋欄的 Tab 與 Shift+F10 要真的按鍵；真滑鼠的 `capsule_hover_run` 與標題列四顆鈕先問擁有者。各票的細節搜「Windows 跳過」。
- 新畫面與新玻璃在 Windows 沒有編譯過，補驗時一起看。

## 現象（票 20 在 winpc 跑到的，2026-11-20）

- `search_and_play_test`：播放後畫面上的時間一直沒到 `0:01` 以後（第 128 行等不到 `0:0[1-9]`）。
- `stream_refresh_test`：同樣等不到時間前進（第 130 行）。
- `preload_test`：三條都紅。「預載後接著播、不再解析」等不到（第 162 行）；「預載的串流被 CDN 拒絕」那條，換到預載那條後 8 秒內沒開始（`Playback stalled: starting for over 8000 ms`），重新解析一次後同樣卡住；HLS 那條 did not complete。
- `parts_test`：整組分 P 播完回到佇列那首等不到（第 171 行）。
- `stream_duration_test`：兩條紅，第三條 did not complete。
- `app_test`、`queue_test` 綠。
- 實跑 `persist_run`（真的 B 站）：搜尋、播第 1 首，log 有 `mpv options set: {vid: no, prefetch-playlist: yes}` 與 `Preloaded the next track`，同一秒 `fmp.exe` 崩潰：事件記錄 1000，錯誤模組 `ucrtbase.dll`、例外 `0xc0000005`、位移 `0x74a92`。
- 同一天 20:52 winpc 又藍屏一次（0x3B，`c000001d`），硬體仍不穩（〈其他已知怪癖〉）；但上面幾個紅每次都在同一處，不像隨機的 VM 當掉，要分清。

## 舊流程的紀錄

（2026-12-25 等擁有者把 winpc 開機；2026-12-29 可以用了。）

## Evidence

- 根因、每一條驗收與補驗清單在 [`docs/evidence/044/report.md`](../evidence/044/report.md)，原始輸出在同目錄。
- `a43b106e`：macOS、iOS、Android 的完整閘門全過，Windows 的 8 個測試檔全過（分兩次跑，中間測試機的顯示卡驅動卡死過一次），真的 B 站過。
- 併進票 074 之後（`0c3afb71`）：Windows 重跑佇列、分 P、預載與 23 項播放驗收，macOS 重跑三個，全過（`after-merge.txt`）。
- 沒做的：擁有者親自聽，放在 `docs/STATUS.md` 的 `## Try`，不擋合併。
- 播完接下一首 322 毫秒，目標 300：不為它再改，擁有者 2026-12-29 知道。

## Review

- 第一輪核准 `649ed31c`（Opus 5.6，沒參與實作）：親自在 macOS 與 Windows 跑過 8 個測試檔，分 P 那個在 Windows 另外多跑 12 次都過，真的 B 站一次。四個不擋合併的問題，三個小的當場修，其餘記進 `docs/ISSUES.md` 第 25 到 27 條。
- 再審核准 `b675872b`（同一位）：只看併入票 074 的衝突與三個小修。
