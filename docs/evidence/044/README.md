# 票 044 的證據

2026-12-29，`winpc`（Windows 11 26300，重裝後），Flutter 3.47.5，debug 版。播放的修正是 `27d6efcd`；補驗跑在它加上這個目錄同一個 commit 的改動上。`--fake` 是本機的假 B 站。

| 檔 | 是什麼 |
| --- | --- |
| `repro.txt` | 修之前：直接看 mpv 與 media_kit 報了什麼。第一段是自己接到下一項，第二段是跳到預載的那條，`[26639]` 到 `[46641]` 卡了 20 秒 |
| `runs.txt` | 系統媒體控制、切歌時間、重開後還原、重新解析、真的 Tab 與 Shift+F10 的輸出 |
| `cdn-range.txt` | 真的 B 站回 403 的原因：Akamai 不收沒寫結尾或超過約 60 MiB 的 `Range`。修正是 `e80fe7cc` |
| `mouse.txt`、`mouse.jpg` | 真滑鼠：播放列膠囊與標題列。Snap Layouts 裡的 App 圖示塗掉了 |
| `restore-and-parts.jpg`、`pages.jpg` | 重開後還原、分 P、選單、曲目資訊、設定、播放頁 |
| `scenarios.dart`、`mouse.ps1` | 量法，見下 |

## 還沒驗的（2026-12-29 晚上擁有者要用 `winpc`，停在這裡）

- `e80fe7cc` 之後在 Windows 用真的 B 站搜尋、播一首、按下一首，與系統媒體控制的封面：`dart run tool/real_run.dart -d windows integration_test/real_run/playback_core_run.dart`。修正之前那次兩首都是 403。
- 系統媒體控制編進去之後，播放中關掉 App 會不會當掉（真滑鼠那次還沒編進去）。
- 改過的 `search_page_run.dart` 在 Windows 重跑（macOS 過）。
- 完整閘門的 Windows 部分。
- Akamai 上的小檔：第一段的結尾超過檔尾時給不給。

## 真滑鼠怎麼重跑

約 1 分鐘，期間不能碰 `winpc` 的滑鼠與鍵盤；先問擁有者。60 秒內有人動過輸入裝置時腳本自己不開始，每次按下前都確認前景與游標底下是 FMP，不是就中止。

1. `scenarios.dart` 複製成 `app/integration_test/zz_scenarios.dart`，`tool/winpc/sync.sh` 同步。
2. 在 `winpc` 的 `C:\fmp-wt\app` 建置：`flutter build windows --debug -t integration_test/zz_scenarios.dart --dart-define=FMP_SCRATCH_DATA=fmp-real-run --dart-define=FMP_REAL_RUN_DIR=C:/fmp-wt/rr --dart-define=FMP_REAL_RUN_SHOT_PS1=C:/fmp-wt/shot.ps1 --dart-define=FMP_REAL_RUN_FAKE=true`。
3. `mouse.ps1` 複製到 `C:\fmp-wt\`，`tool/winpc/run_task.sh fmpmouse C:/fmp-wt/mouse.ps1`，結果在 `C:\fmp-wt\mouse.log` 與 `C:\fmp-wt\mouse\`。

`scenarios.dart` 用環境變數 `ZZ` 選情境、每次重開 App，一次建置可以跑很多個（`flutter test` 每個檔都要重新建置 2 分半）。

## 23 項播放驗收（`playback_acceptance_test.dart`）

23／23。按下一首 66 毫秒，自動接下一首 3 與 44 毫秒，3 小時長片（限速 3 MB/s）414 毫秒出聲，伺服器不給資料到下一首出聲 10.7 秒。

`next_time_run` 量到播完接下一首 322 毫秒，超過 300 的目標。這是「mpv 報換到下一首」到「新的位置開始往前」；mpv 在上一首的聲音還剩約 0.24 秒時就換（`repro.txt` 的 `previous audio still playing; continuing` 與 `playback restart complete @ -0.241631`），聽得到的空檔比這個數字短，沒有錄音量過。
