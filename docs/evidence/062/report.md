# 票 062 的回報

## 1. 做完了沒有

macOS 的每個驗收例子都過。不放心的地方：

- Windows：真的 libmpv 上的音量沒有量過（`winpc` 暫停使用）。換算照 mpv 0.36.0 的原始碼寫，有單元測試；量測的情境寫好了，一次都沒跑過，可能要先修才跑得動。
- iOS、Android 還沒跑，等核准後的完整閘門。
- 重開 App 有一次 18 秒內沒有回應，沒有閃退報告，之後重開五次兩輪都正常，原因沒有查到。

## 2. 每個驗收例子

在 `README.md` 的表。程式是 `419c752c`；之後只改了一條測試的等法與證據。

## 3. 我定的

- **音量**：`AudioBackend.setVolume(gain)`，`gain` 是波形的倍數，不是滑桿位置；滑桿位置三次方才是倍數，拉到一半聽起來才像一半。之後響度平衡乘在倍數上。設定是 `playback/volume.dart` 的 `volumeProvider`，存在 `playback.volume`。拉到底是靜音，還原時回到開始拉的地方。
- **浮層的尺寸**：144×36，右緣對齊播放列（播放頁是進度條），離它 8；滑桿長 112、粗 5，滑鼠移上去或拖動時 8；喇叭鈕 32、圖示 19；離開 160 毫秒才收；出現與收起 160 毫秒，同時往上 6，減少動態效果時只淡。50% 以上是大聲的圖示。滾輪一格約 5%，鍵盤一次 5%。
- **按下的變形沒有用套件的 `touch.flex`**：它只改自己那片鏡片的大小，`Glass` 的裁切、邊光、陰影與字都在外面，會裂開。改成整塊一起變（`app/glass/glass_flex.dart`）。長條的高度最多放大 4%，不然字會被拉高。
- **列高**：現在每種清單的列高都固定（66、62、72、76），兩行曲名也在裡面，所以不必算兩種高。移除中的殘影與讓出位置的那列高度會變，要捲過去時才加總，不建列。
- **焦點外框**：佇列的列和清單一樣寬，畫在外面會被裁掉，改畫在列裡面。
- **Mac 選單列的「佇列」**：選單打開時才掛上按鍵，關著的時候 ↩ 與 Delete 照舊進 Flutter。
- **多選的右鍵選單**只有下一首播放、加入佇列；佇列裡是「移除 n 首」。選到的歌播放後不清掉選取。
- 間距的架構測試有 26 個舊檔在例外清單（`test/architecture/spacing_guard_test.dart` 的 `_notYet`）；搬過來的多選動作列也在裡面，因為這次不能改它的樣子。

## 4. ARCHITECTURE.md 的草稿

〈依賴規則〉鍵盤焦點那條改成：

> - 鍵盤焦點的捲動只走一條路：外殼在使用者按 Tab 或方向鍵後發 `FocusMovedNotification`，頁面用 `revealInPage` 捲（`ui/shell/shell_page.dart`）。清單的選取、焦點與按鍵用 `TrackListController` 加 `TrackList`、`TrackListRow`（`ui/common/track_list.dart`），頁面只給由上到下的順序、怎麼播、開什麼選單與多的按鍵；它不碰播放、佇列與 provider。列用 `TrackRow`。搜尋頁還沒接，仍直接用 `TableFocus` 與 `SelectedRow`。
> - 畫面的間距只用 `FmpSpace`，`test/architecture/spacing_guard_test.dart` 擋；還沒換的舊頁列在那裡，換一頁刪一行。

〈模組圖〉`app/lib/playback/` 那列加：音量（`volume.dart`）；倍數經 `AudioBackend.setVolume` 給後端，換播放器時由 `RelayedBackend` 先設好再載入。

## 5. 下一個人要知道的

- 不搶前景的實跑：`flutter test -d macos` 會把 App 拉到前景。`sound_lab.dart` 用 `open -g` 開、視窗幾乎透明，可以送滑鼠與按鍵、取畫面。
- 幾乎透明的視窗用 ScreenCaptureKit 錄是全黑；排到最後面又會被整個蓋住、不更新。
- macOS 的輸入欄裡 Tab 由系統的輸入法轉給 App，模擬的按鍵走不到。
- 在頂端空白處連點兩次會放大視窗，寫情境時別拿它當「點空白處」。
