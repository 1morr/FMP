# 票 083 的證據：裝置鎖拆成三把

2026-12-30，12 核、32 GB 的 Mac。同一天有別的專案與別的票在用同一台電腦，系統負載在 6 到 751 之間；每一次的負載都在 `timing.txt`。

## 驗收

| Done when | 怎麼驗 | 看到什麼 | commit |
| --- | --- | --- | --- |
| 一個 worktree 跑 Android，另一個同時跑 macOS，兩邊都過 | `together.sh`：兩個真的 worktree、真的鎖，各跑 3 個 integration_test | 16:18 到 16:23 那一輪 6 個測試全過，macOS 三個檔有 96% 以上的時間和 Android 重疊（`timing.txt`） | `a9c172fb` |
| 同一種裝置，後到的等，印出誰、從何時 | `split_device_lock_test.dart`，暫存 repo 的兩個 worktree 跑真的包裝指令，三種裝置各一次 | 印出 `held by worktree …, pid …, since …`，前一個放掉才跑。真的鎖上也等過舊分支，印的格式一樣 | `4cd8d1eb` |
| 當掉或被強制結束，鎖自動放開 | 同上，`kill -9` 持有者 | 下一個立刻拿到 | `4cd8d1eb` |
| 完整檢查做完一種就放那一把 | `full_gate_test.dart`、`device_lock_failure_test.dart`，外部指令換成假的 | 每個指令執行時只持有自己那台；測試失敗、寫不了 `.holder` 時也放 | `b5ee1947` |
| 舊分支同時在跑，不會一起動同一台 | `split_device_lock_test.dart`，用拆開之前的包裝指令（`test/tool/support/old_branch/`） | 兩個方向、三種裝置都互擋。真的跑時也多次等 `r080`、`t080` 等舊分支放鎖才開始 | `4cd8d1eb` |

## 真的跑一次完整閘門

2026-12-31 00:02 到 00:56，commit `dc877c6a`（已併 main `a15b8b28`），`--skip-windows`，用 `gate_run.py` 看著跑，每一步與每把鎖的時間在 `gate.txt`。

- 結束碼 0：macOS、iOS、Android 各 11 個 integration_test 全過，其他步驟也全過。Windows 的步驟全是 SKIP，沒有驗。
- 裝置鎖各拿了：macOS 17:41、iOS 14:33、Android 12:37，之後獨占那一段三把一起拿 2:59。前一段放掉，下一段才拿。拆開之前，這 47 分 51 秒三台會一起鎖住。
- 整次占住機器（`heavy.py`）54:09，裝置鎖以外是建置與快速檢查。
- 當時沒有別的 worktree 要裝置，所以這次沒有遇到等待。

## 計時測試要不要獨占

先定的規則：只有同時跑才失敗的檔改成獨占。逐次紀錄在 `timing.jsonl`（`summary.py` 整理成 `timing.txt`）。

| 平台 | 檔 | 單獨 | 同時 |
| --- | --- | --- | --- |
| macOS | `preload_test` | 5/5 | 7/7 |
| macOS | `stream_duration_test` | 5/5 | 7/7 |
| macOS | `playback_acceptance_test` | 5/5 | 7/7 |
| Android | `playback_acceptance_test` | 5/5 | 3/5 |
| Android | `preload_test` | 沒量 | 4/4 |
| Android | `stream_duration_test` | 沒量 | 3/3 |

Android 的 `playback_acceptance_test` 因此獨占（`full_gate.dart` 的 `androidAlone`），其他不必。

- 沒過的 2 次：S20 有 12 秒等不到位置前進（16:13，負載 9 升到 63）；S03 出聲花 5732 ms，門檻 5000 ms（16:47，負載 194）。
- 次數少，別的專案的負載也沒辦法控制，所以這只說明「同時跑比較容易失敗」，不是量出了原因。單獨跑也有一次在負載 197 時過。
- 上表不含 4 次模擬器中途消失，`timing.jsonl` 裡照實記成失敗，都沒有測試項目判定失敗：
  - 3 次是同時跑的時候模擬器當掉（14:36:50、14:41:06、14:50:33）。
  - 1 次是 16:32 單獨跑、還在等鎖，測試沒開始模擬器就不在了。沒有當機報告，原因不明；別的票收尾時也會關掉模擬器。
- 模擬器總共當掉 4 次，第 4 次是 16:52:03，在上面 S03 沒過的那一次裡：S03 先失敗，之後模擬器才當掉，所以仍算測試沒過。
- 系統的當機報告有這 4 份（`qemu-system-aarch64-headless`），堆疊都是模擬器自己的卡死偵測（`HangDetector` 呼叫 `GenerateDumpAndDie`）：主執行緒 15 秒沒回應，它就把自己結束。4 次都發生在和 macOS 同時跑的時候，那幾次結束時的負載是 187 到 337。所以同時跑不只讓計時測試變慢，也可能讓模擬器當掉；完整檢查的 `android` 那一段不獨占，之後可能因此變紅。
- 期間記憶體可用比例最低 31%。

## 模擬器出聲會不會搶走 Mac 的「正在播放」

看 `mediaremoted` 的系統 log，沒有按面板或送媒體鍵。

- Android：16:13 到 16:24 一直在跑播放測試，log 裡沒有模擬器。
- iOS：17:30 到 17:31 跑 `stream_duration_test`，那段時間沒有新的程式登記成「正在播放」。這個測試只確認會播，沒有確認它用到系統媒體控制，所以帶著系統媒體控制的 App 還沒驗。

## Android 建置不留 Rust 的除錯資訊

`android_build.py` 量一次（`android-build.json`，commit `4cd8d1eb`）：`build/fjs` 4.8 GB、`build/app` 2.6 GB，124 秒。cargo 行程裡讀到 `CARGO_PROFILE_DEV_DEBUG=0`、`CARGO_INCREMENTAL=0`；三個架構的 `libfjs.so` 都沒有 `.debug_info`，`incremental` 目錄是空的。沒有自己量改之前的大小；大腦給的參考值是約 13 GB（`build/fjs`）與約 16 GB（全部）。

## 重跑

    python3 -I docs/evidence/083/timing.py macos solo 1 <結果.jsonl 的絕對路徑>
    docs/evidence/083/together.sh <另一個 worktree> 1 <結果.jsonl 的絕對路徑>
    docs/evidence/083/alone.sh 5 <結果.jsonl 的絕對路徑>
    python3 -I docs/evidence/083/summary.py docs/evidence/083/timing.jsonl

都會照規矩拿裝置鎖。`android_build.py` 的路徑寫死這張票的 worktree，要在別處跑先改。
