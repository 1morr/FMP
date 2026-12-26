---
status: done
phase: 5
feature: 播放
needs: 046
reviewed: 71366784
---
# 補上播放核心兩個極短時間的漏洞

現在：兩個動作在幾毫秒內撞在一起時，本機轉送會多留一個沒人用的伺服器、多重開一次播放，或移錯預載的下一首。
做完：這兩種撞在一起的情況都有測試守著，不再多做白工。

## Request
> 好，都照建議

（票 060 的獨立審查重現的兩個問題，不擋合併，2026-12-26 開票。）

## Done when
- 監聽 socket 失效後同時探活兩次：兩次都回報成功、網址的埠不變，原本的埠沒有被沒人用的伺服器佔著。
- 預載的下一首還在交給播放器的那幾毫秒按下一首：那一首正常出聲，清單裡沒有被多移掉一項。
- 上面兩條各有一個測試，在修之前是紅的。
- 23 項播放驗收在 macOS 再跑一輪，全過。

## Approach
1. 轉送的探活與重開共用同一個進行中的 `Future`。
2. 預載等播放器收下才算數；just_audio 那邊移除前先確認清單超過一項，和 media_kit 一樣。

## Notes
- 位置：`app/lib/playback/backends/relay/stream_relay.dart` 的 `listen()`、`relayed_backend.dart` 的 `preload()`、`just_audio_backend.dart` 的 `preload()`。

## Evidence

索引在 [`docs/evidence/068/README.md`](../evidence/068/README.md)，程式是 `27ff0246`。
- 三條新測試在修之前都紅（[輸出](../evidence/068/red.txt)），修完綠；真的 macOS 播放器修前 5 次都接不到再下一首，修後 5 次都接上。
- 23 項播放驗收：macOS 兩輪（工人與審查者各一）、iOS 與 Android 模擬器各一輪，都是 23／23；預載 3 項與網址過期 1 項在兩個手機模擬器也過。
- 沒驗的：真機、Windows。

## Review

沒參與實作的 session（Gemini 4 Neon）核准 `71366784`：把三個修法逐一拿掉，對應的測試都變紅；另外試了七種邊界情況，沒有新的卡死。
它查了 just_audio 改清單時的鎖：原本就有，正常操作幾乎遇不到，真的卡住時再換一次歌或等 25 秒會換新的播放器。
