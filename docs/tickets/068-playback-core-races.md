---
status: review
phase: 5
feature: 播放
needs: 046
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
