# 票 088 的證據

程式在 `c8d0ced1`，之後的 commit 只動實跑工具、情境檔與這個目錄。合併時要改的文件（含挑歌規則）在 [merge-notes.md](merge-notes.md)。

`mac.jpg`、`narrow.jpg`、`phone.jpg` 是真的 App 加假音源，封面是色塊。`sizes.jpg`、`skip.jpg` 由 `home_shots.dart` 畫出來，不開 App，字型與玻璃不是真的，只看版面。改之前的首頁是 [086 的 app-home](../086/app-home.jpg)。真的音源的截圖有真封面，不放。

| 驗收例子 | 怎麼驗 | 結果 |
| --- | --- | --- |
| 大卡看得到第一首；按播放從它開始，播完接下一首，不會播完就停 | `runs.txt`、`mac.jpg`、`phone.jpg`：出聲的就是大卡上那首；拖到最後 3 秒，自己接下一首；往下 25 首，後面還排著歌，60 首沒有重複 | 過 |
| 換一首：最上面的封面移走換成下一首，正在播時聲音也換 | `runs.txt`、`mac.jpg` 的中途那格、`skip.jpg`；停著時不出聲在 `mix_test` | 過 |
| 剛裝好、沒聽過歌：從推薦歌單和榜裡挑 | 實跑都是清空資料後第一次打開；只有推薦歌單時在 `mix_test` | 過 |
| 標題切到某個音源：只挑那個音源的 | `runs.txt`、`mac.jpg`、`phone.jpg`；正在播的不停 | 過 |
| 播不了的跳過；最近播過的不會馬上又出現 | `phone.jpg` 第三格：要登入的那首跳過、接著播；`mix_pool_test`、`mix_test` | 過 |
| 沒有網路又沒有可以挑的：大卡不出現，捷徑補滿 | `mix_card_test`、`mix_test` | 過（自動測試） |
| 按別的歌再回來、使用者自己加歌、清空、換一張歌單 | `runs.txt`；`mix_test` 的 `with the queue` | 過 |
| 關掉再開：停在同一首、不出聲，按播放接著播、照樣補歌；存的讀不懂或對不上就是一般的佇列 | `runs.txt` 第二段；`mix_test` 的 `opened again` | 過 |
| 只有一首可挑，隨機、列表循環、單曲循環開著 | `mix_test` 的 `only one song to pick` | 過 |
| 播放的每個階段 × 每個操作，加上「隨心聽」與「換一首」 | [combinations.txt](combinations.txt) | 47,000 種都過 |
| 鍵盤、點擊區、對比、很大的字、減少動態效果 | `mix_card_test` | 過 |
