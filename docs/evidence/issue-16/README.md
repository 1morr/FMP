# Issue 16：播放列在面板旁邊溢出

macOS 27.0.1 的實跑截圖（debug 版，1x JPEG），`before-*` 是 e09a2616 的播放列，
`after-*` 是修好的這個 commit。檔名是「視窗寬-深淺色-狀態」：`closed` 面板收著，
`moving` 過場途中（膠囊約 185 寬），`open` 面板開著。`sheet-light.png`、
`sheet-dark.png` 把播放列那一條改前、改後並排。

曲目與封面是假的、不聯網、資料在隔離目錄。情境是臨時檔，沒有提交：
`dart run tool/real_run.dart -d macos <情境>`，視窗高 640。

- 改前：排版溢出 2 次（框架對同一個排版物件只報一次），截圖上有黃黑條紋。
- 改後：0 次。

掃 560 到 1300 寬、含過場每一幀的檢查是 `app/test/ui/now_playing_test.dart`
的 `the capsule at every width`。
