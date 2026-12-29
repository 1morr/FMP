# 票 074：工人回報

## 1. 做完了沒有

做完了，合併前要看這幾點：

- `native tests macos` 有一條紅：`testRemembersATiledWindow`，單獨重跑仍紅。這張票沒改 `app/macos/`；沒有在改之前的版本上重跑對照。
- Windows 沒驗（測試機不能用）；手機只在 iOS 模擬器實跑了第一段情境（Android 跑的是整合測試），重開情境只在 macOS。
- 票要求的另一個檢查者（播放核心與存下的資料）還沒做。
- 性能九項 ok，但「300 首記憶體成長」是 29.4 MB，上限 30 MB。
- 我的一次時間上限只殺掉了裝置鎖的包裝程式，底下的實跑沒鎖又跑了幾分鐘，和另一個 session 的 `review_tab_run` 共用 `fmp-real-run`；那邊那幾分鐘的結果可能要重跑。

## 2. 分支

`1morr/t074-temporary-play`，最後一個 commit 見 `git log`（這份回報是最後一個）。沒有合併、沒有 push。

## 3. 驗收例子

見 [`README.md`](README.md) 的表。閃的原因和票推測的一致：把舊的夾擋放回去，`up_next_test`「dropped above」的兩條就紅（放下後停在低一列）。

## 4. 我自己定的事

沒有點名 skill。沒改資料庫 schema，沒加依賴。

- 佇列模型：臨時播放時 `currentIndex` 代表「接下來的第一格」，拖動不改它，換的是格子裡的歌（`Queue.move`／`moveToNext`／`playNext` 的 `currentIsUpNext`）。
- 保存：臨時播放放在現有的設定表（鍵值，照 Android SharedPreferences 的用法），`playback.temporaryPlay`（JSON：整組曲目、第幾個、停住記號）與 `playback.temporaryPlayPositionMs`；臨時播放時 `queue_states.positionMs` 記 0。讀不懂只刪這兩筆。
- 票沒寫、我定的：臨時播放時「下一首播放」與「移到下一首」排到「接下來」最前面（原本會排在被打斷那首的後面）。要改回來只動 `currentIsUpNext` 兩處。
- 臨時播放的歌就是「接下來」第一首時，「＋」顯示已加入。
- 被打斷那首出現時由上往下讓出位置的動畫保留（`DESIGN.md`〈被打斷的那首〉，決定 0154 只拿掉圖示、進度線、時間）。
- 佇列是空的、試聽歌播完或播失敗後，不再當成臨時播放，重開就沒有了（和原本一樣）。

大腦要跟著改的文件：`DESIGN.md`（〈被打斷的那首〉、列高表的 72）、`GLOSSARY.md`〈臨時播放〉、`docs/design-brief.md` 列出設定的地方、`docs/ARCHITECTURE.md`（設定表也存臨時播放）、`docs/ISSUES.md` 第 2、3 條。

## 5. 下一個人需要知道的

- macOS 沒有 `timeout`。給實跑設上限要放在 `device_lock.dart` 裡面、殺整個行程群組；從外面殺包裝程式會放掉鎖、留下子行程。
- `searchResultAt(n)` 在結果出現前直接丟例外，不能拿給 `waitFor`。
- 寬視窗的佇列面板一直開著時，`openQueue` 不多出一格畫面，斷言前要 `waitFor`。
- 中寬度的佇列浮層開著時，點別處只會關掉浮層。
- 把列拖到清單上緣會自動捲動，widget 測試量位置時要避開。
- 語言選單的順序是 跟隨系統、繁體中文、English、简体中文。
- 真音源用量：搜尋兩次（第一次情境出錯重跑）、播一首。
