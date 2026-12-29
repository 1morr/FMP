# 票 075 的證據

合併 074 與 main 之後要再跑一次的，寫在最後一節。

| Done when | 怎麼跑的、看到什麼 | 在哪裡驗的 |
| --- | --- | --- |
| 斷網停在原地、載入圈、提示一次、不跳歌 | 真的 App：`macos-waiting.jpg` | macOS，`ad8eb7df` |
| 5 秒內接著播（30 秒、5 分鐘） | 30 秒：約 0.6 秒。真的等 5 分鐘：1.9 秒 | 30 秒 macOS 與 iOS 模擬器；5 分鐘 macOS |
| 等時暫停，恢復後不出聲 | 恢復後等 6 秒都是暫停，再按從原位置播 | macOS（App）、iOS 模擬器（驗收） |
| 等超過 10 分鐘變暫停 | 時鐘往前撥 10 分鐘，不是真的等：`macos-paused-after-10-minutes.jpg` | macOS |
| 等時按下一首 | 換到那首等，恢復後約 0.6 到 2 秒從頭播，不算失敗 | macOS、iOS 模擬器 |
| 預載有多少播多少 | 這首播完接到下一首，播了手上的 29.9 秒才停 | macOS |
| 斷網時點新歌 | 停在那首等，恢復後約 0.6 秒播 | macOS、iOS 模擬器 |
| 只有網址壞：先換備用 | 接著播，音源只問過一次；都不行才要新的，再不行跳下一首 | macOS、iOS 模擬器 |
| 重試從剛才的位置 | 停在 0:39，按提示上的「重試」從 0:39 播：`macos-broken-url.jpg` | macOS |
| 每 30 秒最多問一次音源、不寫滿 log | 斷 5 分鐘：問 0 次，握手累計 162 次。log 進出各一行（單元測試） | macOS |
| App 剛開沒有網路 | 重開後按播放就等，恢復 1.2 秒後從 0:40 播：`macos-restarted.jpg` | macOS |
| Mac 睡眠再喚醒 | 只送系統的睡眠、喚醒通知，加上斷線與時鐘跳 2 小時；恢復 3.1 秒後接著播。**沒有真的睡過** | macOS |

- `red.txt`：改之前的結果，7 個例子紅。其中「斷網比緩衝短」是測試自己的時限太短，不是 App 的問題。
- `runs.txt`：上面數字的來源。情境檔是 `app/integration_test/network_loss_acceptance_test.dart` 與 `app/integration_test/real_run/network_*_run.dart`。
- 音源、CDN 與斷線都是假的（本機），沒有動這台機器的網路。假 CDN 恢復時先給一段快的；若一直壓在 5 KB/s，從歌的中間恢復會超過 5 秒，因為播放器先開開頭再跳過去。

## 怎麼分清「沒有網路」和「這個網址壞了」

`ways-to-tell.dart.txt`、`handshake-only.dart.txt` 是量法，`ways-to-tell.txt` 是結果。這台機器開著 VPN 型的連線。

| 情況 | 只連 TCP | TLS 握手驗憑證（採用） |
| --- | --- | --- |
| 正常的主機 | 連上，13 毫秒 | 成功，67 毫秒 |
| 不存在的網域 | **也連上**，13 毫秒 | 失敗，48 毫秒 |
| 封包消失（192.0.2.1） | **也連上**，8 毫秒 | 3 秒逾時 |
| 被攔截（像登入頁） | **也連上** | 失敗，11 毫秒 |
| 被拒絕 | 失敗 | 失敗 |

網路介面（NetworkInterface、connectivity_plus）只說有沒有連上 Wi-Fi，後者的官方文件也寫不能拿來判斷能不能連。

## iOS 在背景

- 查到：Apple 文件寫背景中的播放一停系統就凍結 App，要多一點時間該用 background task，不要放無聲音檔（〈Background Execution〉、〈Audio Guidelines By App Type〉）。
- 模擬器看得到：進背景後照樣停在原地等；系統 log 有我們要的那段背景時間。
- 模擬器量不到：背景時間用完。接除錯器等 60 秒、不接等約 90 秒都沒有收回。用完就停在暫停只有單元測試，要在真的 iPhone 上看。

## 還沒做

Android、完整閘門、`perf.dart`、真的 B 站：等 074 併進來再跑。
