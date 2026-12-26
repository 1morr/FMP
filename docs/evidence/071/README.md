# 票 071 的證據

2026-12-27，macOS 27，在 commit `8b825c47` 上驗；審查打回後的修正在 `552bbd6e` 上重錄首頁 1280 寬（`after-home-1280-*`），其他圖沒有重錄；最後一輪在 `3a2fe16d` 上重跑全部 RunnerTests，沒有重錄。改之前的錄影是 `73b07c1d`。App 用假資料入口 `app/integration_test/real_run/window_app.dart`（profile 版；原生測試是 debug 版），不聯網、不出聲。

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

`xcodebuild test-without-building … -only-testing:RunnerTests`，合成事件。在 1120×700（Retina）與 1280×720 兩個螢幕各跑一次（`TEST_RUNNER_FMP_TEST_SCREEN=0`、`=1`），各 26 條全過；下面是第一個螢幕的：

```text
** TEST EXECUTE SUCCEEDED **
testGoingStraightBackInDoesNotDrift() Passed 8秒
testWindowAndLightsComeBackExactly() Passed 1秒
testAnInterruptedPressDoesNotSwallowTheNextDoubleClick() Passed 5秒
testDoesNothingWhenTheSystemSettingIsNone() Passed 2秒
testDoesNothingWhenTheWindowWasAlreadyTheSizeOfTheScreen() Passed 2秒
testFillsAWindowThatIsNotQuiteFull() Passed 3秒
testFillsTheBigScreenAfterAVisitToOneTheSizeOfTheWindow() Passed 4秒
testFillsTheRoomTheDockLeftAndThenGoesBack() Passed 4秒
testFillsTheScreenAfterTheResolutionShrankAndGrew() Passed 5秒
testFitsBesideTheDockThatShowedAndThenGoesBack() Passed 4秒
testGoesBackAfterTheMaximizedWindowWasMoved() Passed 3秒
testGoesBackAfterTheSystemFilledTheWindow() Passed 2秒
testGoesBackAfterTheZoomButton() Passed 2秒
testGoesBackWhenTheScreenIsShorterThanTheWindowCanBe() Passed 2秒
testMaximizesOnceThenGoesBackAtEveryHeight() Passed 9秒
testMinimizesWhenTheSystemSettingIsMinimize() Passed 4秒
testTheGapsBetweenTheLightsBelongToTheSystem() Passed 11秒
testZoomsWhenTheSystemSettingIsZoom() Passed 2秒
testLightsFitInTheRailAfterTheWideLayout() Passed 0.23s
testLightsFollowTheDesignInTheWideLayout() Passed 0.07s
testLightsShowInTheSystemSpotWithoutASidebarOrRail() Passed 0.23s
testLightsSitInTheRailAfterLaunch() Passed 0.00047s
testLightsStayAfterAppearanceChange() Passed 0.41s
testLightsStayAfterTitleChange() Passed 0.26s
testBackBufferCacheSizeCheckIsInstalled() Passed 0.0013s
testRapidBackAndForthResizesDoNotCrash() Passed 30秒
```

- 第一輪的 6 個 `TitleBarDoubleClickTests` 放在改之前的 `MainFlutterWindow.swift` 上都紅。
- 另外用臨時測試試過：真的系統設定（`Fill`）、經輔助使用按真的「Fill」選單放大，再雙擊離頂 10 的地方回到原本的框；合成點擊離頂 29 的收起鈕，播放頁收起。

## 審查打回後的修正

先在 `8b825c47` 的 `MainFlutterWindow.swift` 上跑（只加注入點），再修：

| 測試 | 修之前 |
| --- | --- |
| `testGoesBackAfterTheMaximizedWindowWasMoved` | 紅：回到滿版大小 |
| `testFillsAWindowThatIsNotQuiteFull` | 紅：縮回舊的框 |
| `testTheGapsBetweenTheLightsBelongToTheSystem` | 紅（在修好的檔上換回舊的燈範圍判斷）：兩個縫都叫到 App 的處理 |
| `testAnInterruptedPressDoesNotSwallowTheNextDoubleClick` | 紅：拖過視窗後，下一次雙擊沒反應 |
| `testGoingStraightBackInDoesNotDrift` | 紅：漂移 1 到 2 點 |

- Dock 是注入假的可用範圍測的，沒有動擁有者的 Dock。
- 容差：經輔助使用按真的「Fill」再按「Zoom」，1120×580 變成 1100×560，寬高各少 20；手動四邊各差 20 是各少 40。所以寬高各差 24 以內算最大（最後一輪改成比範圍大超過 24 也不算）。系統的視窗間距目前關著，不改系統設定就打不開，「填滿」留邊時的實際大小沒有量到。
- 紅綠燈的縫交給系統後，系統自己把它當標題列：設定是「填滿」時，雙擊縫仍會填滿，是系統做的。

## 最後一輪

先在 `a94453b1` 的程式上跑新測試，兩個螢幕都紅，再修：

| 情況 | 測試 |
| --- | --- |
| 沒有最大的視窗，到和它一樣大的小螢幕再回來 | `testFillsTheBigScreenAfterAVisitToOneTheSizeOfTheWindow` |
| 最大時解析度變小再變大 | `testFillsTheScreenAfterTheResolutionShrankAndGrew` |
| Dock 隱藏、出現 | `testFillsTheRoomTheDockLeftAndThenGoesBack`、`testFitsBesideTheDockThatShowedAndThenGoesBack` |
| 放大前就和螢幕一樣大 | `testDoesNothingWhenTheWindowWasAlreadyTheSizeOfTheScreen` |

- 最大後拖開（`testGoesBackAfterTheMaximizedWindowWasMoved`）與可用高度比最小高度小（`testGoesBackWhenTheScreenIsShorterThanTheWindowCanBe`）在舊程式上就是綠的，守著不退化。
- 螢幕、解析度與 Dock 都是注入 `visibleFrame` 測的，沒有真的換。
- 半點的框不存在：在兩個螢幕上 `setFrame`、`setFrameOrigin`、`setFrameTopLeftPoint` 給 `.5`，讀回來都是整數。`552bbd6e` 的修正與測試已拿掉。
- 進出過全螢幕以後，系統會把紅綠燈縫裡的點擊轉給 Flutter，App 的雙擊因此被叫到。以前各測試類別並行、各開一個 App，所以沒看到；`testTheGapsBetweenTheLightsBelongToTheSystem` 現在進出一次全螢幕再驗，修之前是紅的。
- `Runner.xcscheme` 的 `parallelizable` 關掉了：並行時兩個 App 搶同一個螢幕，可用高度會在 579 到 581 之間變。

## 沒驗到

真的滑鼠：雙擊、按住空白處拖動、點頂端按鈕，以及全螢幕時滑鼠移到最上面叫出紅綠燈。
