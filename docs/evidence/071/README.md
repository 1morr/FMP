# 票 071 的證據

2026-12-27，macOS 27，在 commit `8b825c47` 上驗；改之前的錄影是 `73b07c1d`。App 用假資料入口 `app/integration_test/real_run/window_app.dart`（profile 版；原生測試是 debug 版），不聯網、不出聲。

螢幕是 1120×700 與 1280×720 兩個，1000×700 與 1400×880 放不下，改用 1000×690 與 1280×690；雙擊的 900×600 改用 900×560。

## 全螢幕

錄影：`swiftc -O record.swift -o record`，`record <pid> <寬> <高> <輸出目錄> [x y]`，再用 `sheet.py` 拼圖。圖上的數字是按下選單後的毫秒；紫色標記是系統的錄影提示。

| 檔案 | 看到什麼 |
| --- | --- |
| `before-*` | 新舊兩份畫面交叉淡化，字疊在一起 |
| `after-*-in.jpg`、`after-*-out.jpg` | 每一格只有一份畫面；大封面沒有先變灰塊 |
| `after-player-fullscreen.jpg` | 收起鈕靠左 16，和右邊一樣 |
| `after-home-fullscreen.jpg` | 側欄頂端沒有空位 |
| `after-three-widths.jpg` | 420、900、1240 寬；首頁和改之前逐像素比，頂端相同 |

從 1000 寬進出首頁會經過寬版的斷點，途中換一次版面。右側清單的小封面在出現的頭一兩格是底色，再淡入（既有的圖片載入樣子）。

## 雙擊與紅綠燈

`xcodebuild test-without-building … -only-testing:RunnerTests`，合成事件：

```text
** TEST EXECUTE SUCCEEDED **
testDoesNothingWhenTheSystemSettingIsNone() Passed 2秒
testGoesBackAfterTheSystemFilledTheWindow() Passed 2秒
testGoesBackAfterTheZoomButton() Passed 2秒
testMaximizesOnceThenGoesBackAtEveryHeight() Passed 9秒
testMinimizesWhenTheSystemSettingIsMinimize() Passed 4秒
testZoomsWhenTheSystemSettingIsZoom() Passed 2秒
testWindowAndLightsComeBackExactly() Passed 2秒
testLightsFitInTheRailAfterTheWideLayout() Passed 0.26s
testLightsFollowTheDesignInTheWideLayout() Passed 0.019s
testLightsShowInTheSystemSpotWithoutASidebarOrRail() Passed 0.22s
testLightsSitInTheRailAfterLaunch() Passed 0.00038s
testLightsStayAfterAppearanceChange() Passed 0.4s
testLightsStayAfterTitleChange() Passed 0.29s
testBackBufferCacheSizeCheckIsInstalled() Passed 0.00058s
testRapidBackAndForthResizesDoNotCrash() Passed 30秒
```

- 同一組 `TitleBarDoubleClickTests` 放在改之前的 `MainFlutterWindow.swift` 上，6 個都紅。
- 另外用臨時測試試過：真的系統設定（`Fill`）、經輔助使用按真的「Fill」選單放大，再雙擊離頂 10 的地方回到原本的框；合成點擊離頂 29 的收起鈕，播放頁收起。

## 沒驗到

真的滑鼠：雙擊、按住空白處拖動、點頂端按鈕，以及全螢幕時滑鼠移到最上面叫出紅綠燈。
