# 合併 064 第二段時要改的文件

第一段的在 [merge-notes.md](merge-notes.md)。

## docs/ARCHITECTURE.md

- 〈目錄結構〉的 `library/`：本地歌單的狀態（`playlists.dart`，每個動作先寫資料庫再重讀，拖動與移除先改畫面）、音樂庫的排序與樣子（`library_view.dart`）已經有了，拿掉「規劃中」裡的本地歌單。
- `ui/`：`library/` 是音樂庫，`playlist/` 多了自己的歌單頁、加入歌單、加歌與改歌單的提示（`local_playlist_page.dart`、`playlist_picker.dart`、`add_songs.dart`、`edit_playlist.dart`），側欄的歌單在 `shell/playlist_nav.dart`。
- 〈快取〉的設定鍵：`library.sort`、`library.layout`（電腦）、`library.layout.phone`（手機寬）。每張自己的歌單的排序記在 `local/<id>`，刪歌單時一起清掉。
- 〈主要流程〉：沒有資料庫時歌單照樣能用，只留到 App 關掉；`toast.databaseUnavailable` 的字改成也說到歌單。

## DESIGN.md

- 6.5 側欄：中寬度的細欄改成只有圖示（40，觸控 44），下面是「＋」與 40 的封面、格子 52；名稱在滑鼠提示裡。
- 第 7 節：桌面的列滑過是 ×、把手、⋯ 三顆，右邊預留三顆的寬，作者那一欄不會動。
- 第 10 節：選了好幾列時封面換成反白的打勾。
- 第 12 節：「現在還沒有歌單功能，沒有『建立歌單』（票 064 補上）」刪掉；按了變成 280 寬的欄位，兩側的封面收到 30、轉 4 度。
- 選單：子選單停 120 毫秒展開，離開 260 毫秒才收，往它那邊斜著移不會關（`glass_menu.dart` 的 `headsFor`）。

## 其他

- 票 065：搜尋頁還沒打字時的新樣子（最近搜尋）沒有在這張做，樣稿的 `#p=search` 是它的。
- `docs/development.md`〈實跑驅動〉：加三支情境 `playlists_look_run.dart`、`playlists_run.dart`、`playlists_restart_run.dart`（接著上一支的資料）。
- `docs/WORKFLOW.md`〈機器擋什麼〉與 `docs/development.md`：`tool/perf.dart` 的 `scroll` 多量一項 `playlist_scroll`（自己的歌單 1,000 首，0 格超過 16.7 毫秒）。
- `CHANGELOG.md` 的 Added：`- **歌單**：建自己的歌單，從任何一首歌的選單加進去；可以改名、拖動調整順序、移除後復原、在裡面找歌或只看一個音源。側欄與音樂庫看得到，點進去整張播`

## 和還沒合併的兩條分支

2026-12-31 試算過，main 沒有新的，這一段以它為準。

- `1morr/fix-80-82`（`a3a7ab16`）：三個語言檔的 `playlist` 段與 `ui/home/shortcuts.dart` 會衝突。語言檔兩邊都留。
- `1morr/t088-play-something`（`7051e417`）：`ui/home/shortcuts.dart` 與 `ui/playlist/playlist_header.dart` 會衝突。捷徑這邊只多了 `LocalShortcut` 一種，與 `shortcutsOf` 的 `mine`。
- 合併後重跑 `local_playlists_test`、`home_page_test`、`playlist_page_test` 與兩支歌單流程。
