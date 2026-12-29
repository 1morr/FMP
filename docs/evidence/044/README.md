# 票 044 的證據

2026-12-29，`winpc`（Windows 11 26300，重裝後），Flutter 3.47.5，debug 版。播放的修正是 `27d6efcd`；補驗跑在它加上這個目錄同一個 commit 的改動上。`--fake` 是本機的假 B 站。

| 檔 | 是什麼 |
| --- | --- |
| `repro.txt` | 修之前：直接看 mpv 與 media_kit 報了什麼。第一段是自己接到下一項，第二段是跳到預載的那條，`[26639]` 到 `[46641]` 卡了 20 秒 |
| `runs.txt` | 系統媒體控制、切歌時間、重開後還原、重新解析、真的 Tab 與 Shift+F10 的輸出 |
| `bilibili.txt` | 真的 B 站在 Windows 與 Android 模擬器：搜尋、播、暫停、下一首；Windows 讀得了哪種封面；播放中關 App 三次 |
| `windows-gate.txt` | Windows 閘門：建置與 8 個測試檔 |
| `after-merge.txt` | 併進票 074 與 main 之後（`0c3afb71`）：Windows 四個、macOS 三個測試檔 |
| `cdn-range.txt` | 真的 B 站回 403 的原因：Akamai 不收沒寫結尾或超過約 60 MiB 的 `Range`。修正是 `e80fe7cc` |
| `mouse.txt`、`mouse.jpg` | 真滑鼠：播放列膠囊與標題列。Snap Layouts 裡的 App 圖示塗掉了 |
| `restore-and-parts.jpg`、`pages.jpg` | 重開後還原、分 P、選單、曲目資訊、設定、播放頁 |
| `scenarios.dart`、`mouse.ps1` | 量法，見下 |

## 真的 B 站，最後一個程式 commit

`a43b106e`，2026-12-29 18:58，`winpc`：搜尋、播放（按下到出聲 2.4 秒，3 小時的長片）、暫停再繼續、按下一首 273 毫秒，系統媒體控制讀回兩首的曲名與封面（`cover=shown`）。修封面之前那次按下一首是 546 毫秒：長片沒有整個讀完，mpv 不會先開下一首（事實 K33），所以要等網路。

還沒驗的：Akamai 上的小檔，第一段的結尾超過檔尾時給不給（另一家 CDN 給）。

## 真滑鼠怎麼重跑

約 1 分鐘，期間不能碰 `winpc` 的滑鼠與鍵盤；先問擁有者。60 秒內有人動過輸入裝置時腳本自己不開始，每次按下前都確認前景與游標底下是 FMP，不是就中止。

1. `scenarios.dart` 複製成 `app/integration_test/zz_scenarios.dart`，`tool/winpc/sync.sh` 同步。
2. 在 `winpc` 的 `C:\fmp-wt\app` 建置：`flutter build windows --debug -t integration_test/zz_scenarios.dart --dart-define=FMP_SCRATCH_DATA=fmp-real-run --dart-define=FMP_REAL_RUN_DIR=C:/fmp-wt/rr --dart-define=FMP_REAL_RUN_SHOT_PS1=C:/fmp-wt/shot.ps1 --dart-define=FMP_REAL_RUN_FAKE=true`。
3. `mouse.ps1` 複製到 `C:\fmp-wt\`，`tool/winpc/run_task.sh fmpmouse C:/fmp-wt/mouse.ps1`，結果在 `C:\fmp-wt\mouse.log` 與 `C:\fmp-wt\mouse\`。

`scenarios.dart` 用環境變數 `ZZ` 選情境、每次重開 App，一次建置可以跑很多個（`flutter test` 每個檔都要重新建置 2 分半）。

## 23 項播放驗收（`playback_acceptance_test.dart`）

23／23。按下一首 66 毫秒，自動接下一首 3 與 44 毫秒，3 小時長片（限速 3 MB/s）414 毫秒出聲，伺服器不給資料到下一首出聲 10.7 秒。

`next_time_run` 量到播完接下一首 322 毫秒，超過 300 的目標。這是「mpv 報換到下一首」到「新的位置開始往前」；mpv 在上一首的聲音還剩約 0.24 秒時就換（`repro.txt` 的 `previous audio still playing; continuing` 與 `playback restart complete @ -0.241631`），聽得到的空檔比這個數字短，沒有錄音量過。
