# 票 062 的證據

2026-12-30，macOS，profile 版，程式是 `419c752c`（併完 main）。畫面是真的 App，音源的回應、封面與歌名是假的，不連音源；視窗幾乎透明、不搶前景，點擊與按鍵直接送進 Flutter，不動游標與鍵盤。

| 驗收例子 | 怎麼驗 | 結果 |
| --- | --- | --- |
| 800×600 按佇列鈕浮出，點外面或 Esc 關掉 | `acts.txt`、`queue-floating.jpg` | 過 |
| 只用鍵盤走進佇列、選、播放、移除、移動，每步看得到焦點 | `acts.txt`、`keys.jpg`。輸入欄裡的 Tab 由系統的輸入法交給 App，這裡直接叫它最後叫的動作 | 過 |
| 按鍵列在右鍵選單與 Mac 的選單列 | `up_next_test`；原生測試 `QueueMenuTests`：列得出來，而且選單關著時不搶 ↩ | 過 |
| 玻璃沒有單格的明暗跳動 | `flicker.txt`、`flicker.jpg`：滑鼠在播放列上移動 20 秒，Flutter 畫的每一格都取下來比；對照組（瞬間換主題）抓得到 | 過 |
| 佇列 1,200 首捲動不掉格，票 061 的檢查通過 | `perf.txt` | 過 |
| 按住播放列與圓鈕放大、朝手指移、放開彈回；捲動時不變形 | `acts.txt` 量的框（656×64 變 661×66.6，放開回到原樣）、`motion_test` | 過 |
| 喇叭鈕出現滑桿，拖動馬上變，系統音量不變；拖到一半移出去不收 | `volume.txt`、`volume-*.jpg`、`volume_button_test` | 過 |
| 靜音與還原；圖示；滾輪；鍵盤 | `volume.txt`、`volume-player.jpg`、`volume_button_test` | 過 |
| 換歌、接到預載的下一首、播放器壞掉換新的、重開，音量都不變 | `volume.txt`：錄 App 送出的聲音量大小 | 過（只在 macOS） |
| 手機沒有喇叭鈕；720×560 看得到曲名 | `phone-volume.jpg`（iOS、Android 模擬器）、`phone-390.jpg`、`volume-720x560.jpg` | 過 |
| 「沒有接下來的歌」換成清單不跳動 | `queue-arrival.jpg`：放慢 6 倍的中途；`up_next_test` | 過 |
| 首頁多選有動作列，右鍵對選到的都生效 | `acts.txt`、`home-multi.jpg` | 過 |
| 分開多選後連按 Delete，每一下都移除；720×560 的動作列不和音量浮層重疊（審查打回） | `review.txt`、`delete-after-multi.jpg`、`bar-and-volume-720.jpg` | 過 |
| 清掉多選後按住 ⌘ 選下一批，只有點到的（審查第二次打回） | `review.txt`、`second-batch.jpg` | 過 |
| 捲遠後點「接下來」回開頭 | `acts.txt` | 過 |
| 拖進度經過按鈕只看得到時間（`docs/ISSUES.md` 第 29 條） | `acts.txt`、`seek-over-buttons.jpg` | 過 |

## 沒有驗到的

- **Windows 的音量**：mpv 的刻度換算照原始碼寫（`player/audio.c`，v0.36.0：`volume` 除以 100 再三次方），有單元測試，但沒有在真的 libmpv 上量過。情境寫好了：`app/integration_test/real_run/volume_run.dart` 與 `volume_restart_run.dart`，還沒跑過一次。
- **玻璃閃爍的量法和票上寫的不同**：票要用 ScreenCaptureKit 錄視窗。幾乎透明的視窗錄出來全黑，排到別的視窗後面又會被整個蓋住、系統不更新畫面，所以改在 App 裡取每一格。這抓得到 App 畫錯的，抓不到系統合成時才出現的。
- **重開 App 有一次沒有回應**：第一次併完 main 後那一輪，重開後 18 秒內連不上試驗入口，沒有閃退報告，記錄也被後面的執行清掉了。之後同一個步驟連續重開五次都正常，原因沒有查到。

## 重跑

在 `app/`：

1. `flutter build macos --profile -t ../docs/evidence/062/sound_lab.dart --dart-define=FMP_SCRATCH_DATA=fmp-062-sound`，把 App 複製到別處；`lab.dart` 不用 define，另外建一份。
2. `swiftc -O ../docs/evidence/062/record.swift -o <暫存目錄>/record`。
3. 都包在 `dart run tool/device_lock.dart -- …` 裡：`python3 -B ../docs/evidence/062/sound.py <App> <record>`、`acts.py <App> <輸出目錄>`、`review.py <App> <輸出目錄>`、`flicker.py <App> <輸出目錄> <dark|light>`；`lab.py <lab 的 App> <輸出目錄> volume` 拍音量浮層。
