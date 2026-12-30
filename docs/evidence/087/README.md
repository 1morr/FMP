# 票 087 第一段的證據：插件與資料

第一段沒有畫面。首頁那一排、歌單頁與播放是第二段，還沒做。介面在 [plugin-interface.md](plugin-interface.md)，合併時要改的文件在 [merge-notes.md](merge-notes.md)。

| 要驗的 | 怎麼驗 | 看到什麼 |
| --- | --- | --- |
| 歌單寫 98 首，就讀得到 98 首 | 錄製打真的網易雲，契約測試重播 `netease/readPlaylist/ninety-eight-songs` | 標 98，讀到 98 |
| 大歌單分頁 | 同上，網易雲 305 首、YouTube 182 首 | 各兩頁，讀到的加上聽不到的等於標示的 |
| 少給要說出來 | 契約測試與 `remote_playlists_test` | 對不上時契約測試紅；App 裡標成不完整並寫 log |
| 一個音源失敗不影響另一個、沒網路用上次的 | `remote_playlists_test` | 過 |
| 限流就停 | 同上 | 30 分鐘內推薦與讀歌單都不送請求，使用者重試才送 |
| B 站有沒有公開推薦歌單 | 事實 F41 | 沒有合適的 |
| 舊資料升得上來 | `upgrade_rehearse.dart`，輸出在 [upgrade.txt](upgrade.txt) | 每一欄相同；升到一半失敗時什麼都沒變；快取表不見時佇列與紀錄照樣打得開 |

契約測試真的擋過一次錯：YouTube 滿 100 支的清單，權杖放在另一層，插件原本讀不到，只給 100 首；錄製時「標 182、讀到 100」紅了才發現。

## 怎麼重跑

在 `app/`：

- `flutter test test/remote_playlists test/plugins test/drift`
- `OUT=<暫存目錄> flutter test ../docs/evidence/087/upgrade_rehearse.dart`，暫存目錄要先建好

YouTube 首頁的 fixture（`recommendedPlaylists/made-up-home`）是手寫的，名稱、作者、id 都是編的：真的內容看得出地區。形狀照 2026-12-30 的回應。

## 沒驗的

- 真的被限流、登入後的私人歌單、超過 737 首的網易雲歌單、超過兩頁的 YouTube 清單。
- `remote_playlists` 模組只用假的回應測過；接真的音源的是插件那一層。
- 沒有開 App，也沒有跑四平台的完整閘門。
