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

## 第三次審查後的修正

放大前的框改成只記有人改的：視窗停下來時大小變了、可用範圍沒變才記；可用範圍也變了就當成系統改的；拉邊緣一律記。`maximizedSize` 拿掉了。`windowWillUseStandardFrame` 和 `isMaximized` 用同一個 `fullFrame`，包含最小大小。

測試版換了 bundle id（沒有提交），和擁有者開著的 FMP Dev 分開。結果：34 條在兩個螢幕（2560×1440、1120×700）都過，分兩次跑：

- 併入 `main` 後的 `bddb3660` 跑全套，含 3 條進出全螢幕的：每個螢幕 33 條過、1 條紅。紅的是 `testGoesBackAfterTheMaximizedWindowWasMoved` 與 `testGoesBackAfterMovingFromATallScreenToAShortOne`，都是測試自己一步換螢幕又改大小（下面說的不記的那種），影響了自己或下一條。
- 測試改成每條都從使用者拉過的框開始（`6bd3795f`，產品程式沒動），雙擊那一組 25 條在兩個螢幕重跑，全過。其他 9 條沒有重跑。

舊程式（`7c7c0614`）上先看過紅的：`testGoesBackAfterTheSystemShortenedTheMaximizedWindow`、`testGoesBackAfterMovingFromATallScreenToAShortOne`、`testGoesBackWhenTheScreenIsShorterThanTheWindowCanBe`。

| 情況 | 停下來時記什麼 | 雙擊 | 測試 |
| --- | --- | --- | --- |
| 一般 | 現在的框 | 填滿 | `testMaximizesOnceThenGoesBackAtEveryHeight` |
| 剛放大 | 不動 | 回放大前的框 | 同上、`testDoesNothingWhenTheWindowWasAlreadyTheSizeOfTheScreen` |
| 最大後拖開 | 不動 | 回放大前的框 | `testGoesBackAfterTheMaximizedWindowWasMoved` |
| Dock 隱藏 | 不動 | 先填滿，再回去 | `testFillsTheRoomTheDockLeftAndThenGoesBack` |
| Dock 出現 | 不動 | 先縮進範圍，再回去 | `testFitsBesideTheDockThatShowedAndThenGoesBack` |
| 換到較大的螢幕 | 不動 | 先填滿，再回去 | `testFillsABiggerScreenAndThenGoesBack` |
| 換到一樣大的螢幕 | 不動 | 回放大前的大小 | `testGoesBackOnAnotherScreenOfTheSameSize` |
| 手動改大小 | 新的框 | 填滿 | `testRemembersTheFrameTheUserDraggedTo` |
| 手動拉到最大 | 不動 | 回拉之前的框 | `testGoesBackAfterTheUserDraggedTheWindowToFull` |
| 一開 App 就最大 | 沒有框 | 不動 | `testDoesNothingWhenTheAppOpenedMaximized` |
| 換到較矮的螢幕，被系統夾短 | 不動 | 先縮進範圍，再回去 | `testGoesBackAfterTheSystemShortenedTheMaximizedWindow`（注入）、`testGoesBackAfterMovingFromATallScreenToAShortOne`（真的兩個螢幕） |
| 可用高度小於 560 | 不動 | 填到 560，拖開後再雙擊回去 | `testGoesBackWhenTheScreenIsShorterThanTheWindowCanBe` |
| 左右分割、輔助使用改大小 | 新的框 | 填滿 | `testRemembersATiledWindow`（直接設框，沒有按真的分割選單） |

- 新規則靠系統在 Dock 變動時送 `didChangeScreenParametersNotification`，才知道可用範圍早就變了。測試裡是自己送的；跑測試時在旁邊聽，Dock 沒有變過，所以沒確認系統真的會送。萬一不送，Dock 變過之後第一次左右分割或輔助使用改的大小不會記下來。
- 拉邊緣是設框加上系統拉完時的通知測的，沒有真的滑鼠。
- 一個動作同時換螢幕又改大小（直接拖到另一個螢幕的邊緣分割）不記，再雙擊兩次回到分割前的框：它和系統夾短分不開。2026-12-27 協調者接受。

## 紅綠燈三種寬度都不動

手機寬、細欄、側欄與播放頁都放在離左 18、離頂 22（`trafficLightsOrigin`），細欄加寬到 80，燈在中間；手機寬頂端留白 32 改成 40。上面幾節裡的舊座標（細欄 14、寬級 24、手機寬在系統原位）到這裡為止。

- 拖動時跳回原位的原因：系統每改一次大小，先把燈放回 (9,9)，再改內容的大小；以前等下一輪 run loop 才排回去。現在在 `windowDidResize` 直接排。
- 合成的滑鼠事件真的觸發了系統的拉邊緣（`willStartLiveResize` 一次）。每一步改完大小當下量三顆燈，900 拉到 720 寬：

| | 步數 | 不在燈位 |
| --- | --- | --- |
| 拿掉 `windowDidResize` | 88 | 88 |
| 修好後 | 88 | 0 |

- `lights-while-dragging.png` 是拖動途中的單張截圖（各取 12 張）。改之前 69 張只有 1 張拍到燈在原位，改之後 67 張都在燈位：合成拖動的步與步之間有空檔，舊程式來得及排回去，重現不出擁有者看到的「整段都在原位」。所以真的滑鼠還要再拖一次確認。錄影不能用，系統會用紫色標記蓋住燈。
- `testLightsNeverMoveWhileTheWindowIsResized`：360 到 1400 寬來回 34 步，每步當下量；拿掉修正時 34 步全紅。
- `lights-home-*.jpg`、`lights-*-all-widths.jpg`：600、720、860 寬的首頁與播放列沒有變擠，360 與 600 寬沒有溢出，燈沒有壓到字或按鈕。

## 沒驗到

真的滑鼠：雙擊、按住空白處拖動、點頂端按鈕，以及全螢幕時滑鼠移到最上面叫出紅綠燈。
