# 票 060 的證據

開工前的材料在 `start/`，做完後的在 `after/`。

| 檔 | 是什麼 |
| --- | --- |
| `after/acceptance.md` | 23 項驗收在 macOS、iOS、Android 的結果與量到的毫秒數 |
| `after/latency.txt` | 模擬網路延遲（新連線 260 毫秒、每個請求 60 毫秒）時，新舊兩版的長片起播與下一首；`latency_cdn.dart`、`latency_run.dart` 是量法 |
| `after/memory-before.txt`、`after/memory-after.txt` | 播 14 小時（1.6 GB）長片時 App 的記憶體與 CDN 送出的量；`memory_cdn.dart`、`memory_run.dart` 是量法 |
| `after/ios-background.txt` | iOS 模擬器：暫停後在背景 40 秒再播，與監聽 socket 死掉後再播；`background_run.dart`、`background.sh` 是量法 |
| `after/entry.txt` | 開真的 App：重開後還原、臨時播放回佇列、隨機與循環、Android 的系統媒體鍵；`entry_run.dart`、`entry_android.sh` 是量法 |
| `after/bilibili-macos.txt`、`after/bilibili-*.png` | 真的 B 站在 macOS：搜尋、播、暫停再繼續、下一首（情境檔 `app/integration_test/real_run/playback_core_run.dart`） |

`*_run.dart` 是量測用的，平常不在 `app/integration_test/`；要重跑先照檔頭複製過去。
