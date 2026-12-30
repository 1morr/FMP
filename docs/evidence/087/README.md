# 票 087 的證據

第二段（畫面與播放）在前，第一段（插件與資料）在後。插件介面在 [plugin-interface.md](plugin-interface.md)，合併時要改的文件在 [merge-notes.md](merge-notes.md)。

## 第二段：畫面與播放

畫面是真的 App（`playlist_lab.dart`）：照 `main` 組起來，真的資料庫、播放器與插件；音源的回應、封面與歌名是假的，音訊無聲。除了 `signed_out` 那一段，都假裝登入了網易雲（`SIGNED_IN`），所以其他截圖的首頁有網易雲的歌單，現在的 App 沒有。視窗幾乎透明、不搶前景，不動游標與鍵盤。輸出在 [acts.txt](acts.txt)。

| 驗收例子 | 怎麼驗 | 結果 |
| --- | --- | --- |
| 沒登入時（現在的 App），首頁那一排與看全部只有 YouTube，存著的網易雲推薦也不出現；網易雲的歌單照樣打得開 | `acts.txt` 的 `signed_out`、`signed-out.jpg`；`remote_playlists_test`（不送請求、有身分時會問） | 過 |
| 登入了網易雲之後：兩個音源交錯；標題點進去看全部 | `acts.txt`、`wide.jpg`、`live.txt`；`playlist_page_test` | 過 |
| 封面移到標頭；名稱、音源、幾首；播放全部、隨機播放、單擊臨時播放 | `acts.txt`、`transition.jpg` | 過 |
| 「305 首，45 首現在聽不到」，不無聲少掉；只有一兩種原因時分開寫 | `acts.txt`：標 305，260 首進佇列；`playlist_page_test` | 過 |
| 現在聽不到的：字變淡、時長旁寫「會員」「付費」「聽不到」；整份播跳過，單擊照舊；整張都是時標頭寫原因、播放鈕停用 | `acts.txt`、`members.jpg`；`play_remote_playlist_test`、`playlist_page_test` | 過 |
| 介面放大：跟著視窗與固定 120% | `scaled.jpg` | 過 |
| 真的音源開一張、播出聲 | `live.txt`（截圖看得出地區，不放） | YouTube 過。網易雲沒登入時還沒出過聲：前三張推薦歌單（59、96、200 首）讀到的每一首都播不了，標頭照實寫，不再去問播放網址 |
| 性能 | `perf.txt` | 九項都 ok |
| 沒有網路：那一排與開過的歌單還在；沒存過的歌單說「沒有網路」，重試讀得到 | `acts.txt`、`states.jpg` | 過 |
| 兩個音源都沒抓到過：整排不出現 | `playlist_page_test`、`remote_playlists_test` | 過 |
| 返回時首頁停在原位 | `acts.txt` 的 `motion` | 過 |
| 減少動態效果時直接換 | `playlist_page_test` | 過 |
| 讀的途中離開頁面：繼續讀；清空：不會回來 | `acts.txt`：離開後 198 首變 396 首，清空後是 0 | 過 |
| 切到 B 站這一排不出現 | 首頁還沒有音源切換（票 086）；B 站沒有宣告這個能力 | 等 086 |

四種尺寸、深淺色都看過：`wide.jpg`（2560、1280）、`small.jpg`（720、390）、`states.jpg`（載入中、空的、沒有網路）。iPhone 模擬器用假音源走過一遍：`phone.jpg`。

### 整份播怎麼做

- 第一頁讀到就播，後面的讀到就接在同一份的最後一首後面；使用者自己加到佇列最後的歌留在更後面。
- 隨機：在第一頁裡隨機挑一首開始；之後讀到的每一首各自插進還沒播的隨機位置，讀完等於整張一起打亂，`queue_fill_test` 用 7,000 次確認每一首出現在每個位置的機會一樣。代價：第一首一定是第一頁的（網易雲前 200 首、YouTube 前 100 首）。開過、存著的歌單一次到位，沒有這個限制。
- 播完第一頁還在讀：等它，讀到就接著播。
- 還沒讀到第一頁時，按了別的歌、上一首、下一首、暫停、繼續、清空、換一張，就不播了。讀的途中清空佇列或換一張，就不再接。
- 讀到一半失敗：提示「只加入了前 N 首」，不自己重試。關掉 App：佇列留著已經讀到的，不接著讀。
- 沒有動 `playback.dart`；改的是 `domain/queue.dart` 與 `queue_controller.dart`。票 084 的組合測試加了六個操作：播放全部、隨機播放整張、第一頁都要會員、下一頁也都要會員、下一頁讀到了、後面讀不到。
- 現在聽不到的（[plugin-interface.md](plugin-interface.md)〈現在聽不到的歌〉）不放進佇列；第一頁都是時接著往下找，找到能播的才開始。

### 和樣稿不同的

- 找歌展開是 180 寬（樣稿 160），「在歌單裡找」才放得下。
- 標頭離頂 74（樣稿 76），間距都用 `FmpSpace`。
- 卡片的播放鈕離邊 8（樣稿 10）。
- 返回鈕一直在同一個位置，捲動後只有名稱和播放鈕淡入；樣稿是換一條新的頂列。
- YouTube 的推薦沒有首數，卡片寫是誰的。

### 沒做的

- 一排卡片只佔一個 Tab（樣稿的鍵盤說明）：現在一張一個，方向鍵可以走。
- 依歌名、歌手排序是照字碼，不是筆畫或拼音。
- 「加入音樂庫」「更新」：匯入歌單才有。音源篩選：公開歌單只有一個音源，等票 064。

### 重跑

在 `app/`：

1. `flutter build macos --profile -t ../docs/evidence/087/playlist_lab.dart --dart-define=FMP_SCRATCH_DATA=fmp-087-lab`
2. `dart run tool/device_lock.dart -- python3 -B ../docs/evidence/087/acts.py <App> <輸出目錄> <段>`，段是 `walk`、`states`、`motion`、`looks`、`signed_out`。
3. 手機：`dart run tool/real_run.dart -d ios --fake integration_test/real_run/playlist_run.dart`；不加 `--fake` 是真的音源，省著跑。沒登入，所以現在只會開 YouTube 的；`phone.jpg` 和 `live.txt` 裡網易雲的部分是改之前跑的。

## 第一段：插件與資料

| 要驗的 | 怎麼驗 | 看到什麼 |
| --- | --- | --- |
| 歌單寫 98 首，就讀得到 98 首 | 錄製打真的網易雲，契約測試重播 `netease/readPlaylist/ninety-eight-songs` | 標 98，讀到 98 |
| 大歌單分頁 | 同上，網易雲 305 首、YouTube 182 首 | 各兩頁，讀到的加上聽不到的等於標示的 |
| 少給要說出來 | 契約測試與 `remote_playlists_test` | 對不上時契約測試紅；App 裡標成不完整並寫 log |
| 一個音源失敗不影響另一個、沒網路用上次的 | `remote_playlists_test` | 過 |
| 限流就停 | 同上 | 30 分鐘內推薦與讀歌單都不送請求，使用者重試才送 |
| 音源一直給下一頁時停得下來 | 同上；前景與背景重讀都試，權杖每次不同、兩個輪流 | 停在 200 頁或 10,000 首，標成不完整；5,000 首的歌單整張讀得完。撞到上限的也存起來，重開 App 不再讀 200 頁 |
| YouTube 首頁那一排靠不靠得住 | 2026-12-30 三次真的回應 | 三次都有歌單，6、10、10 張（事實 F42） |
| 存 5,000 首時畫面停多久 | 在 Mac 上用 debug 模式各存 8 次，量 1 毫秒計時器的最長間隔 | 原本 38 到 104 毫秒，分段寫之後 2 到 4 毫秒 |
| B 站有沒有公開推薦歌單 | 事實 F41 | 沒有合適的 |
| 舊資料升得上來 | `upgrade_rehearse.dart`，輸出在 [upgrade.txt](upgrade.txt) | 每一欄相同；升到一半失敗時什麼都沒變；快取表不見時佇列與紀錄照樣打得開 |

契約測試真的擋過一次錯：YouTube 滿 100 支的清單，權杖放在另一層，插件原本讀不到，只給 100 首；錄製時「標 182、讀到 100」紅了才發現。

## 怎麼重跑

在 `app/`：

- `flutter test test/remote_playlists test/plugins test/drift`
- `OUT=<暫存目錄> flutter test ../docs/evidence/087/upgrade_rehearse.dart`，暫存目錄要先建好

YouTube 首頁的 fixture（`recommendedPlaylists/made-up-home`）是手寫的，名稱、作者、id 都是編的：真的內容看得出地區。形狀照 2026-12-30 的回應。

## 資料庫審查留下的

- 快取表的頁本身損壞時不會自己好：那張歌單每次都重抓，存不進去；佇列與紀錄不受影響。要修得重建表，這次沒做。
- 資料庫檔被截掉一半時整個從空的開始：原本就有的行為，票 064 的備份還原會處理。

## 沒驗的

- 真的網易雲上，跳過聽不到的歌之後第一首出不出聲：推薦歌單前三張讀到的沒有一首播得了。
- 登入或成為會員之後，網易雲給的 `pl` 會不會跟著變。
- 官方歌單超過兩頁時下一頁怎麼重複：只看過一張 101 首的。
- 真的被限流、登入後的私人歌單、超過 737 首的網易雲歌單、超過兩頁的 YouTube 清單。
- Android、Windows、iPad 與真的 iPhone；四平台的完整閘門。
- 報讀軟體與中文輸入法。
