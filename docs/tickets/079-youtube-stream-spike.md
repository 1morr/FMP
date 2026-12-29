---
status: done
reviewed: a935cd95
phase: 6
feature: 音源
kind: spike
---
# YouTube 現在不登入，用哪個方式拿得到能播完的整首歌？

2026-09-30 的實驗在 Windows 和 Android 上播得出來，但 YouTube 每隔幾個月就改防護，Mac 和 iPhone 當時沒試。答案出來之後，YouTube 那張票（080）才定得了用哪個 client、用現成函式庫還是自己寫。

## Request
> 什麼時候真的能夠使用？其他音源什麼時候加？什麼時候能夠至少做到舊版的基礎功能，什麼時候所有功能？

> 好，都照建議

（2026-12-30。同意 YouTube 和網易雲提前，和 Phase 5 的畫面工作同時做。）

## Done when
- 用三首公開的歌（一般長度、超過一小時、近期上傳）比過至少三個 client，每個都寫出：拿不拿得到、有沒有整首的長度、要不要 PO token、有沒有 Apple 平台能播的 AAC。
- 抓開頭、中間、結尾各一段都是 200 或 206，不是只有前 60 秒。
- 比過兩種寫法：打包 YouTube.js，和自己直接呼叫 InnerTube。寫出大小、載入時間、壞掉時要改多少、授權。
- 至少一個組合在 macOS 用現有的轉送與播放器從頭播到中段、再跳到結尾都有聲音。
- 建議寫明主用哪個、備援哪個，以及怎麼發現它又被擋了。

## Approach
1. 從封存的實驗分支接著試，先用 Node 查每個 client 現在給什麼。
2. 選兩個候選，在插件引擎裡跑，量載入時間與大小。
3. 用 macOS 的播放器實際播出選中的那個。

## References
- `git show archive/youtubejs-probe-20261106:research/youtubejs-probe.md`：2026-09-30 的實驗，VISIONOS client 可用、ANDROID_VR 不行。
- [YouTube.js](https://github.com/LuanRT/YouTube.js)：版本、授權與近期的 issue。
- `docs/research/facts-sources.md` 的 F8、F10、F11，`docs/research/facts-platforms.md` 的 M5。

## Notes
- 全程匿名，不用擁有者的帳號、不產生假的登入。請求做最少，不批次、不迴圈。
- 插件引擎還沒有 POST 時（077 做完前），引擎裡的測試用假的宿主函式接，不改產品程式。
- 不寫繞過付費、年齡或地區限制的做法；拿不到的歌照實寫拿不到。
- 簽名網址寫進證據前遮成 `***`。

## Evidence

- 答案：拿得到，用 IOS_PRODUCER，自己呼叫 InnerTube（[決定 0161](../decisions/0161-youtube-client-and-own-innertube.md)）；不做備援（[決定 0160](../decisions/0160-no-youtube-fallback.md)）。
- 數字、每個 client 的結果與試做程式在 [`docs/evidence/079/`](../evidence/079/README.md)，在 `fc2c97f2` 上做，產品程式沒有改。
- 沒照 Notes 做的：VISIONOS 要求驗證後沒有停，換匿名身分又送了 8 次請求，README 有逐次列出。

## Review

- 第一輪核准 `a935cd95`（Opus 5.6，沒參與實作）：重跑對得上，IOS_PRODUCER 連續讀過約 113 秒的量，在 macOS 播完一首。查出 README 少寫了 5 次越線的請求與匿名 cookie，合併時補正。
