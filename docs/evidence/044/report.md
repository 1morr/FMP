# 票 044 回報

## 1. 做完了沒有

Windows 播放修好了，補驗清單做完，除了下面這些：

- **還沒跑**：`queue_test`、`stream_duration_test` 在最後一個程式 commit（`a43b106e`）上的 Windows 閘門。`winpc` 在 19:13 顯示卡驅動卡死、被硬關機，打斷了前一個；後一個因為連線失敗沒開始。兩個在修正 `27d6efcd` 的程式上跑過、是綠的（合成一次建置），那之後改過轉送、媒體控制與封面，所以要補。約 6 分鐘，各開一次視窗。
- 閘門的 Windows 部分是照 `check.dart` 的指令一條條跑，不是 `check.dart` 自己跑的。
- `parts_test` 在 Windows 紅過兩次、斷在不同地方：一次是測試少等一幀（已改），一次是「加入佇列後開始播」等了 30 秒。後者之後 18 次、加閘門一次都沒再出現，原因沒查到；那段時間有人在用 `winpc`。測試現在失敗時會印出 App 的 log。
- 播完接下一首量到 322 毫秒，目標 300。mpv 在上一首的聲音還剩約 0.24 秒時就報換歌，聽得到的空檔比較短，沒有錄音量過。
- Akamai 對「結尾超過檔尾」的請求（小檔的第一段）給不給，沒碰到機會驗；另一家 CDN 給。
- 「擁有者親自聽」照任務書不做。

## 2. 分支和 commit

`1morr/t044-windows-playback`，程式最後一個 commit 是 `a43b106e`，之後只有證據。`b3a4f21e` 的訊息提到的 `sync.sh` 與一處測試，實際在下一個 commit `d2ffefa2`。

## 3. 驗收例子

| 例子 | 結果 |
| --- | --- |
| 修之前的 repro 與根因 | 下面〈根因〉，輸出在 `repro.txt`、`cdn-range.txt` |
| 完整閘門 | macOS、iOS、Android 全綠（`a43b106e`，`--skip-windows`）。Windows 建置過，8 個測試檔過 6 個，2 個還沒跑。票寫的 `HLS 那條`在 `preload_test` 裡，過 |
| Windows 實跑（真的 B 站） | `a43b106e` 過：搜尋、播放、暫停再繼續、按下一首 273 毫秒。在這之前同一支跑過兩次：17:33 被 403 擋住，18:29 過 |
| 23 項播放驗收 | `a43b106e` 上 23／23；數字在 `README.md` |
| 擁有者聽過 | 沒做 |

〈現象〉逐條，修之前重跑（`b3a4f21e` 之前的程式，播放核心已在 12-26 重寫）：

| 現象 | 重寫後還在不在 |
| --- | --- |
| `search_and_play_test` 時間不前進 | 不在 |
| `stream_refresh_test` 時間不前進 | 修之前沒有單獨重跑；修之後過 |
| `preload_test` 三條紅 | 前兩條還在，HLS 那條不在 |
| `parts_test` 整組播完回不到佇列 | 修之前沒有單獨重跑；修之後過 |
| `stream_duration_test` 兩條紅 | 修之前沒有單獨重跑；修之後過 |
| 預載時 `fmp.exe` 崩潰（`ucrtbase.dll`） | 沒再出現，全天沒有 `fmp.exe` 當掉的紀錄；沒有找到當時的原因 |

補驗清單：

| 項目 | 結果 |
| --- | --- |
| `persist_run` 接 `restore_run` | 過，停在 1:05，從 1:05.07 接著播 |
| `refresh_run` | 過；情境照重寫後的行為更新，403 由轉送換網址，log 是 `Renewing the stream: status 403` |
| `next_time_run` | 按下一首 100–123 毫秒；播完接下一首 322 毫秒 |
| 系統媒體控制 | 編譯過、改成預設打開。曲名、作者、封面、播放、暫停、上一首、下一首、拖進度、媒體鍵都有作用，第一首時上一首停用；縮到工作列 10 秒走了 10 秒；播放中關 App 三次都正常結束 |
| 分 P、臨時播放 | 過 |
| 真的 Tab 與 Shift+F10 | 過 |
| 真滑鼠的播放列膠囊 | 過。小瑕疵：拖動經過按鈕時，按鈕的提示會蓋住時間泡泡 |
| 真滑鼠的標題列 | 過。現在只有三顆鈕，票寫的第四顆已經不在 |
| 新畫面與新玻璃 | 編譯過，首頁、搜尋、播放頁、設定、音樂庫看過，正常（`pages.jpg`） |

## 根因

1. **接到預載那首後卡住。** 目前這條播完時，mpv 先報 `eof-reached`，幾毫秒後清單位置才換到下一項。後端照報播完，播放層就自己去載入下一首，帳上還沒換，於是又跳一次；`load` 等 `duration` 事件確認開好，兩首一樣長就沒有事件，等滿 20 秒，看門狗在 8 秒先報卡住。修法：後面還有項目時，播完由位置改變來報；長度直接問 mpv。
2. **真的 B 站 403。** 轉送一次要到檔尾，Akamai 不收。Windows 與 Android 都中，Apple 平台走 HLS 分段所以沒事。修法：每次最多要 8 MiB。
3. **媒體浮層沒有封面。** Windows 讀不了 webp。修法：App 用封面快取取圖、轉成 PNG 交給 runner。

## 要寫成事實的

- mpv 0.36（`media_kit_libs_windows_audio` 1.0.9）：observe 的屬性讀到的值和上次一樣就不發事件。換檔後長度相同時沒有 `duration` 事件。出處：mpv v0.36.0 `player/client.c` 的 `send_client_property_changes`；`repro.txt`。
- 同上：清單後面還有項目時，播完會先報 `eof-reached=yes`，約 5–10 毫秒後 `playlist-playing-pos` 才變；這時上一首的聲音還在輸出（`previous audio still playing; continuing`，新的那首從 -0.24 秒起算）。出處：`repro.txt`。
- media_kit 1.2.6：`play()` 在 `state.completed` 時會跳回清單第 0 項重播；`jump()` 先呼叫 `play()`。收到開始放檔的事件時，不管有沒有暫停都把 `playing` 設成 true，只有 `pause()` 或 `open(play: false)` 之後不會。出處：`lib/src/player/native/player/real.dart` 的 `play`、`jump`、`MPV_EVENT_START_FILE`。
- media_kit 預設 `cache-on-disk=yes`，在 `winpc` 每次開檔 log 都有 `lavf/error Failed to create file cache.`，播放照常。出處：`repro.txt`、mpv `demux/demux.c`。
- 事實 K33 補充：`prefetch-playlist` 在 Windows 實測有效（`Using prefetched/prefetching URL.`）；目前這條沒有整個讀完時（例如 3 小時長片）不會先開。
- B 站 CDN：`upos-hz-mirrorakam.akamaized.net` 對沒有 `Range` 或沒寫結尾的回 403，1.6 MB 的檔也是；166 MB 的檔一次 60 MiB 給、61 MiB 不給。`upos-sz-mirrorcosov.bilivideo.com` 沒寫結尾照給，沒有 `Range` 回 567。事實 F24 記的 2026-11「一次傳完整個檔」已經不成立。出處：`cdn-range.txt`，2026-12-29。
- Windows 系統媒體控制的 `Thumbnail` 用網址給時，jpg、png 顯示得出來，webp 沒有。出處：`bilibili.txt`。事實 W6 待重驗的「時間軸不會自己前進」沒有定論：App 每約 5 秒推一次位置，讀回跟著走。
- `query user` 在主控台工作階段的閒置時間一直是 `none`，不能判斷有沒有人在用；要在桌面工作階段裡讀 `GetLastInputInfo`。

## 4. 自己定的

- 任務書沒有點名 skill。
- 鎖拆成兩把：Mac 那把檔名不變，`winpc` 是 `fmp-winpc.lock`，包裝指令加 `--winpc`。舊 worktree 的完整閘門只拿 Mac 那把就去碰 `winpc`，和新的不互斥。
- `real_run.dart --fake`：假的 B 站，用 `HttpOverrides` 把 App 的連線轉到本機，產品代碼不動。
- `tool/winpc/system.ps1`：Windows 的系統動作；`menu_key_run.dart` 是新情境。`search_page_run`、`track_info_run`、`playback_core_run` 有過期或漏了 Windows、手機的地方，一起改了。
- 封面轉成 PNG 放在 Windows 自己那層，沒有改插件的網址：不影響其他平台，也不增加手機流量。架構檔的媒體控制那列可以補一句。
- 完成後的版面、佇列與存檔（074 的範圍）沒動。074 與 075 合併後，照票再跑一次播放驗收。

## 5. 下一個人要知道的

- `winpc` 重裝後，SSH 的預設 shell 是 cmd。`tool/` 的腳本已經明寫 `powershell`；`scripts/experiments/` 的還沒改。
- 停掉 `winpc` 上跑到一半的工作，刪排程工作不夠，`flutter`、`cmake` 會繼續跑並占住 `C:\fmp-wt\app`，要用 `taskkill /T` 停掉那支 `powershell`。
- `run_task.sh` 的 SSH 以前斷線會永遠等，現在約 15 秒放棄再試。但斷線後 `test.log` 可能是上一個測試的：看綠燈時要對 log 第一行的檔名。`check.dart` 每次先刪遠端 log，沒有這個問題。
- 在既有的建置目錄改 CMake 選項的預設值不會生效，要先刪 `CMakeCache.txt`。
- 全新建置約 13 分鐘，多半在編 fjs 的 Rust；`flutter test` 每個檔再 2 分半。要跑很多情境時照 `README.md` 的做法合成一次建置。
- Android 模擬器冷開機後，Wi-Fi 要過一陣子才連上，也會繼承 Mac 的代理環境變數；開跑前先確認連得到。

### `winpc` 穩不穩

| 時間 | 事 |
| --- | --- |
| 15:22–15:40 之間 | SSH 斷一次，機器沒重開。同一段 RustDesk 服務（15:34）與 `Sunshine.exe`（15:36，`0x80000003`）異常終止 |
| 16:41 前後 | 又疑似斷一次：Mac 這邊的 SSH 卡住，`winpc` 的工作照常跑完 |
| 19:13 | 擁有者切換解析度後畫面卡住，19:15:46 按電源鍵。沒有藍屏代碼。大腦查到顯示卡看門狗的傾印與 `nvlddmkm` 事件 14 共 35 筆 |

`fmp.exe`、Dart 與編譯器全天沒有當掉。

### 切換解析度時 FMP 會不會加重顯示卡的工作（只看程式，沒實跑）

- FMP 沒有處理 `WM_DISPLAYCHANGE`，解析度改變本身不會觸發任何工作。視窗跟著變大小或 DPI 變了才會（`win32_window.cpp` 的 `WM_SIZE`、`WM_DPICHANGED`）：畫面子視窗跟著改大小，Flutter 重建畫布、重畫。每次改變做一次，沒有迴圈。
- 視窗是最大化時一定會變大小，那一刻要配新的畫布，玻璃的模糊與折射也要用新尺寸重畫，是一般視窗縮放的工作量。
- 播放中的畫面更新有節制（`paced_clock.dart`），不在前景時不畫。
- 當時 FMP 多半不在畫面上：`preload_test` 在 19:13:22 結束，下一個測試 19:13:30 前後開始，前兩分半都在建置、沒有視窗。建置吃 CPU，不用顯示卡。傾印只知道是 19:13，和 `preload_test` 收尾的先後分不出來。
- 看不出 FMP 會造成驅動卡死。驅動若已經不穩，任何用 GPU 的視窗在那一刻都可能碰上。
