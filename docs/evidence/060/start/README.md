# 開工材料

2026-12-26 的實驗留下的，不是成品，照抄或重寫都可以。

- `SPEC.md`：這條縱切的行為規格。`slice_api.dart` 是驗收用的介面。
- `acceptance_test.dart`、`fragmented_mp4.dart`、`fragment_template.dart`：23 項驗收，macOS 上用真的播放器加本機的假 B 站、假 CDN。`package:PKG` 換成套件名。
- `slice_for_current_app.dart`：把現有的 `app/` 接到那個介面的接頭。
- `experiment.patch`：在現有程式上改到 23／23 的一版，對 `14a7acca`。已知的缺點：限速 3 MB/s 時，3 小時的長片 4.6 秒才出聲（現有的程式 0.4 秒）。

現有的程式過 18 項，沒過的是 S06、S12、S14、S21、S23，macOS 跑兩輪、iOS 27 模擬器一輪都一樣。

驗收寫好後改過四處：S09 的期望時長算錯；S14 改成限速，原本整首先緩衝完了；S12、S14 的重新解析次數從剛好一次放寬到最多兩次；S20 的觸發點從 9.75 秒放寬到 9.4 秒。
