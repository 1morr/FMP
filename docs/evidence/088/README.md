# 票 088 的證據

App 的程式在 `fe613b5f`，之後的 commit 只動實跑的假音源與這個目錄。`perf.txt`、`combinations.txt` 跑在 `c8d0ced1`，兩個之間 App 只差大卡歌名的右內距。合併時要改的文件（含挑歌規則）在 [merge-notes.md](merge-notes.md)。

`mac.jpg`、`narrow.jpg`、`phone.jpg` 是真的 App 加假音源，封面是色塊。`sizes.jpg`、`sizes-phone.jpg`、`skip.jpg` 由 `home_shots.dart` 畫出來，不開 App，字型與玻璃不是真的，只看版面。改之前的首頁是 [086 的 app-home](../086/app-home.jpg)。真的音源的截圖有真封面，不放。

| 驗收例子 | 怎麼驗 | 結果 |
| --- | --- | --- |
| 大卡看得到第一首；按播放從它開始，播完接下一首，不會播完就停 | `runs.txt`、`mac.jpg`、`phone.jpg`：出聲的就是大卡上那首；拖到最後 3 秒，自己接下一首；往下 25 首，補到 40 首都不同，後面還有 12 首；重開後再 20 首，補到 60 首 | 過 |
| 換一首：最上面的封面移走換成下一首，正在播時聲音也換 | `runs.txt`、`mac.jpg` 的中途那格、`skip.jpg`；停著時不出聲在 `mix_test` | 過 |
| 剛裝好、沒聽過歌：從推薦歌單和榜裡挑 | 實跑都是清空資料後第一次打開；只有推薦歌單時在 `mix_test` | 過 |
| 標題切到某個音源：只挑那個音源的 | `runs.txt`、`mac.jpg`、`phone.jpg`；`mac.jpg` 最後一格正在播的還是原來那首 | 過 |
| 播不了的跳過；最近播過的不會馬上又出現 | `mix_pool_test`、`mix_test` 的 `songs that cannot be played`；連續 3 首播不了會停，這條規則沒變 | 過 |
| 沒有網路又沒有可以挑的：大卡不出現，捷徑補滿 | `mix_card_test`、`mix_test`，沒有實跑 | 過 |
| 按別的歌再回來、使用者自己加歌、清空、換一張歌單 | `runs.txt`；`mix_test` 的 `with the queue` | 過 |
| 關掉再開：停在同一首、不出聲，按播放接著播、照樣補歌；存的讀不懂或對不上就是一般的佇列 | `runs.txt` 第二段；`mix_test` 的 `opened again` | 過 |
| 只有一首可挑，隨機、列表循環、單曲循環開著 | `mix_test` 的 `only one song to pick` | 過 |
| 播放的每個階段 × 每個操作，加上「隨心聽」與「換一首」 | [combinations.txt](combinations.txt) | 47,000 種都過 |
| 鍵盤、點擊區、對比、很大的字、減少動態效果 | `mix_card_test` | 過 |

窄視窗（720 寬）在播與重開後停著的樣子在 `narrow.jpg`。故意改壞挑歌、補歌與重開的程式九處，對應的測試都紅。效能九項都在門檻內（`perf.txt`）。完整閘門（`--skip-windows`）在 `gate.txt`：整份跑的那次是紅的（iOS 挑到別張票的模擬器、Android 沒開模擬器），沒過的 15 項在同一個 commit 補跑都過，沒有一次整份全綠。

## 第二輪：審查打回後改的

已併 main `a7199fdb`。`gate.txt`、`perf.txt`、圖、iPhone 與真的音源的實跑都是改之前的，這輪沒有重跑；macOS 實跑、播放組合與相關測試重跑都過（`runs.txt`、`combinations.txt` 最後一段）。

| 問題 | 改法 | 怎麼驗 |
| --- | --- | --- |
| 佇列只加不減，約兩週後不再挑聽過的 | 補歌時只留最近走過的 50 首，更早的裡面隨心聽放的拿掉；`playback.mix` 記的位置也跟著變少 | `mix_test` 模擬每天 30 首、20 天：佇列最多 76 首，每天 8 到 22 首是聽過的，沒有連播同一首；改之前紅。上一首、隨機開關、重開、使用者自己加的各一條。實跑重開後再往下 80 首：76 首，上一首與下一首都對 |
| 歌單標了無法播放、以前聽過的還會被挑 | 打開 App 時讀出存著的歌單標了無法播放的，都不挑 | `mix_test`，拿掉那個判斷就紅 |
| 1280 寬用鍵盤按播放，焦點掉了 | 原因是大卡從並排改成直排時換了元件（Row 與 Column），整個重建。兩種排法改成同一個 `Flex`，尺寸沒變，捷徑本身沒動 | `mix_card_test` 照同樣的操作：焦點還在播放鈕，按一次 Tab 到「換一首」；用舊的排法就紅 |

## 第三輪：複審核准後，合併前再修的

| 問題 | 改法 | 怎麼驗 |
| --- | --- | --- |
| 自己加 7 首以上、輪到它們時大卡消失 | 目前這首之後沒有隨心聽的歌就補一批；還沒補好之前大卡留著原來的樣子，真的沒有歌可以挑才不見 | `mix_test` 三條：一路聽過去、直接跳過去、可以挑的都被自己排進去，每一次更新大卡都不是空的；改之前都紅。`mix_run.dart` 加了一段，真 App 過 |
| 視窗寬 857 到 864 時按鈕那列超出最多 3.6 | 按鈕不再受歌名那一欄的右邊界限制，位置沒變 | `mix_card_test` 掃 850 到 870，每 1 像素；改之前紅 |

重跑的範圍同第二輪（`runs.txt`、`combinations.txt` 最後一段）。

## 自己決定的

- 挑歌與佇列的規則都先問過，寫在 [merge-notes.md](merge-notes.md)；下面是沒問的。
- 還不知道有沒有歌可挑時，大卡的位置先放灰塊，捷徑不會跳一下。
- 很快按過、沒出聲的歌也算走過，不會馬上又被挑到。
- 只有一兩首可挑時，後面的封面只畫有的，不重複畫同一張。
- 鍵盤先到大卡，再到捷徑。
- `real_run.dart` 加了 `--udid`，指定用哪一台 iPhone 模擬器。
- 假網易雲原本把播不了的歌標成播得了，實跑因此紅過一次（`runs.txt` 的〈之前紅的一次〉），改成和真的一樣。

## 要知道的

- 連續遇到 3 首播不了會停下來，和其他佇列一樣。標了無法播放的歌不會挑進來，真的音源那次 20 首裡 0 首被鎖，但遇到音源標錯時仍可能停。
- 聽過的歌還很少時，大多來自榜與推薦歌單。
- 手機的系統字放到 1.9 倍以上時，迷你播放器與底部導覽的字會超出；這次之前就這樣，沒有改，merge-notes 建議開 issue。

## 沒驗的

- Windows、Android 上實際操作大卡；Android 只有閘門的建置與 integration_test。
- 登入之後的真的音源；真的音源只播了兩首，補歌與重開只用假音源驗。
- 真的斷網時的大卡，只有自動測試。

## 重跑

在 `app/`：

- `flutter test test/mix test/ui/mix_card_test.dart test/playback/combinations`
- `OUT=<暫存目錄> flutter test ../docs/evidence/088/home_shots.dart`，目錄要先建好。
- `dart run tool/real_run.dart -d macos --fake integration_test/real_run/mix_run.dart`，接著同樣參數跑 `mix_restart_run.dart`。
- iPhone：`dart run tool/real_run.dart -d ios --udid <udid> --fake integration_test/real_run/mix_run.dart`
