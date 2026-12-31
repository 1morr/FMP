# 合併 064 第一段時要改的文件

## docs/ARCHITECTURE.md

- 〈模組圖〉的表 `app/lib/data/`：加歌單（`playlist_store.dart`）與備份（`database_backup.dart`）。
- 〈主要依賴〉的「資料庫與設定」：`sqlite3` 3.9.1 改成直接依賴（版本沒變），開 drift 之前檢查檔案、做備份用，只在 `data/`。
- 〈快取〉加「歌單」與「備份」兩條，內容取自 [design.md](design.md)。抓得回來的快取表列在 `DatabaseBackups` 的 `_caches`：之後加新的快取表要一起加，不然會進備份。
- 〈快取〉「播放紀錄」那條的「啟動時由 `openStorage` 讀回」前面多了檢查整個檔、必要時還原。
- 〈測試策略〉「drift 的 schema」：版本號現在寫在 `AppDatabase.version`，`schemaVersion` 回傳它。

## 決定

- 0167 補上：切回 App 時已經換日也備份；檔案不見或 0 位元組而有備份時也還原；升級前的備份做不成就不升級；備份不含快取；壞檔只留 2 份。
- 新的一個：歌單的表與排序鍵（[design.md](design.md)〈表〉〈順序〉〈之後怎麼接〉）。

## 給之後的票

- **匯入平台歌單**：同一首在一張歌單裡只有一列，遠端裡重複的歌只留第一次出現的，首數會比遠端少，**畫面上要說清楚為什麼**。
- **票 064 第二段**：`PlaylistStore` 還沒有接 Riverpod 的狀態。改名後 `list_plays` 記的名稱與封面還是上次整份播時的，捷徑要用歌單現在的；刪歌單時資料庫裡的次數一起刪了，記憶體裡的要另外叫 `ListPlays.forget`。建歌單的預設名稱、去空白、最長 80 字由畫面處理。
- **改插件的曲目 id 格式**：`playlist_tracks` 也要一起搬（`track_columns.dart`）。
- **登入**：平台事實 A1 說舊版因為 Keystore 金鑰不會跟著還原而關掉整個 Android 備份；新版還開著，做登入時要再決定。

## 其他

- `docs/ISSUES.md` 第 79 條的前半修好了；慢慢拖視窗的測試沒有量捷徑高度那一半還在。
- `docs/research/facts-platforms.md` 加了 A8。
- `docs/development.md`：Android 的資料在 `files/`，備份在 `files/backups/`。
- `CHANGELOG.md` 的 Added：`- **資料**：資料庫每天在本機自動備份一次，留 7 份；檔案壞掉時用最近一份還原，並說是哪一天的`
