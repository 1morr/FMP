# Issues

已經知道哪裡不對的都在這裡；還不知道行不行的在 `docs/STATUS.md` 的 `## Unverified`。

## 1: Windows 上播放時間不前進，預載下一首會崩潰
- status: fixed
- from: agent
- ticket: 044

2026-11-20 在測試機上看到。播放核心之後重寫過，還沒在 Windows 重跑，先看現象還在不在。

試法：在 Windows 搜尋一首、播放，讓它自己播完：接著播下一首，時間照走，不卡住。

## 2: 試聽時「接下來」的第一首拖不動，別的歌放上去會閃到它下面
- status: fixed
- from: you
- ticket: 074

> 當前臨時播放時，接下來播放的第一個歌曲即之前在播放的那個歌曲無法被拖動，還有我拖動下方可以拖動的歌曲到這個歌曲上面時會停一下之後就閃去這個歌曲下面了，動畫有問題。

試法：佇列有三首以上時點另一首試聽，把「接下來」的第一首拖到後面，再把別首拖到最上面：放下後都停在放的位置。

## 3: 試聽到一半關掉再開，正在試聽的歌不見了
- status: fixed
- from: you
- ticket: 074

> 另外當前臨時播放時，程序重啟了之後那個臨時播放的就沒有了，合理嗎這個

試法：試聽一首、拖到 2:00，關掉 App 再開：停在那首的 2:00，沒有自動播放；按播放從那裡接著播。

## 4: 斷網約 20 秒就跳到下一首，按「重試」從頭播
- status: fixed
- from: agent
- ticket: 075

試法：播到一半關掉 Wi-Fi，等手上的播完，會停在原地顯示載入圈；打開 Wi-Fi，幾秒內從同一個位置接著播。

## 5: 5K 全螢幕捲動首頁，GPU 吃到 24.1%
- status: closed
- from: agent
- ticket: 072

不修，擁有者 2026-12-29 接受（[決定 0157](decisions/0157-accept-5k-scroll-gpu.md)）：沒有掉格，主要是整個視窗每一格都重畫，門檻改成 30%。

## 6: 螢幕很矮時，放大後移開視窗，雙擊頂端回不到原本的大小
- status: open
- from: agent

macOS 的可用高度小於 560（視窗最小高度）才會遇到，例如 1280×720 的螢幕加很大的 Dock。系統把放大的框夾到可用範圍，比 App 算的矮。位置在 `app/macos/Runner/MainFlutterWindow.swift` 的 `fullFrame` 與夾框。票 071 第四輪審查發現，擁有者 2026-12-27 同意延後。

## 7: 試聽的歌連續播不了、又移除最後一首之後，下次播不了會提早停住
- status: open
- from: agent

停下來後，連續失敗的次數沒有歸零。票 069 第三輪審查發現，極少見。

## 8: 暫停時拖過進度、清空佇列、再加回同一首，會從剛才拖到的地方開始
- status: open
- from: agent

票 069 第三輪審查發現，極少見。

## 9: 選單鍵（Shift+F10）極快連按時，選單開錯地方
- status: open
- from: agent

選取的列看得到時，同一格畫面內接著換頁、開播放頁或按 ↓，選單會留在新頁上或開成上一首的；列剛捲出畫面、還沒卸掉時，隔一格連按兩次，選單會開在視窗最上面。位置在 `app/lib/ui/common/table_focus.dart` 的 `openMenu`。票 050 第四輪審查發現，擁有者 2026-12-26 同意先合併。

## 10: 隨機加列表循環播完一輪後關掉隨機，上一輪拖過的歌仍排在正在播的後面
- status: open
- from: agent

重新打亂時不清掉上一輪拖過或「下一首播放」的記號（舊票 M1 票 08）。要清得先把沒在原順序裡的曲目補進原順序。

## 11: 大封面載入失敗時，先出現的小封面也不見，只剩灰底
- status: fixed
- from: agent
- ticket: 076

試法：大封面載入失敗很難自己遇到。遇到時，右側面板和播放頁會留著先出現的小封面，不變灰底。審查者用真的會回 404 的網址試過。

## 12: 依賴漏洞的檢查可以用另一種設定整個略過某個套件，不必寫理由與到期日
- status: fixed
- from: agent

試法：不用試，之後有人用那種寫法略過套件，自動測試就會擋下來。

## 13: 新加的 0.x 套件用多行寫法時，忘了排除在更新群組外，測試不會提醒
- status: fixed
- from: agent

試法：不用試，之後新加的 0.x 套件把版本寫在下一行，忘了排除時自動測試會提醒。

## 14: 播完一組分 P 的自動測試偶爾失敗
- status: open
- from: agent

`app/integration_test/parts_test.dart` 第 243 行，在 macOS 單獨跑三次會失敗一次，票 076 改之前的程式也一樣。原因沒查：可能是測試等得不夠，也可能是播放真的偶爾接不上。

## 15: Windows 和 Android 上，有些 B 站的歌搜得到卻播不出聲音
- status: fixed
- from: agent
- ticket: 044

2026-12-29 在 Windows 用真的 B 站試到，兩首都這樣，伺服器回 403；在 Mac 上用同一個網址重現了。B 站用的 Akamai CDN 拒絕一次要太大的範圍，App 在這兩個平台會一次要到檔尾，要改成分段要。macOS 與 iOS 不受影響。

試法：在 Windows 或 Android 搜尋 B 站的歌，連點幾首：每首都出得了聲。

## 16: 視窗約 760 寬、佇列面板開著時，播放列的內容擠出邊界
- status: fixed
- from: agent

試法：macOS 視窗縮到約 620 寬，按播放列的佇列鈕。播放列會收掉下一首與封面，曲名還在，沒有東西擠出去；關掉面板就全部回來。約 760 寬的那次在修正的分支和改前的版本都沒有重現。

## 17: 只用鍵盤選到「接下來」第一首時，焦點外框只剩下緣
- status: fixed
- from: agent
- ticket: 062

上緣和左右被清單切掉。票 074 審查發現，那張票沒有改到外框。

試法：佇列裡只用鍵盤走到「接下來」第一首，外框四邊都看得到。

## 18: 連換 300 首歌的記憶體檢查會隨機過或不過
- status: fixed
- from: agent

`dart run tool/perf.dart` 的這一項，同一個版本量出來從 -28.6 到 +29.4 MB，靜止時就會跳 40 到 80 MB，門檻卻是 30 MB。現在這個數字證明不了有沒有漏記憶體，要換量法。票 074 審查量到。

試法：不用試。改成停畫、回收垃圾後才量還留著的記憶體；同一個版本十幾次都只多 1 到 4 MB，每首漏 200 KB 一定不過（`docs/evidence/issue-18/`）。

## 19: 選單開著時由程式換頁，選單會留在新頁上，Esc 關不掉
- status: open
- from: agent

選單開著時滑鼠和 ⌘, 都換不了頁，沒找到正常操作碰得到的路。票 076 審查發現，改之前就有。

## 20: 打開 App 的瞬間剛好讀不到佇列，佇列會先備份再被清空
- status: open
- from: agent

資料庫暫時忙線（例如 `SQLITE_BUSY`）和資料真的壞掉走同一條路：`app/lib/app/storage.dart` 把資料庫另存一份，再清掉佇列。備份還在，但畫面上佇列是空的。應該先重試，確定壞了才清。本來就有，票 074 的資料檢查發現。

## 21: 平板約 600 到 628 寬、佇列面板開著時，螢幕閱讀器讀不到播放鈕
- status: open
- from: agent

太窄時播放鈕也收起來（第 16 條的修正），改前讀得到。空白鍵仍可以播放、暫停，關掉面板就回來；桌面不受影響。收掉播放鈕那一段也沒有測試守著：平板那條測試在這個寬度沒有真的打開面板。放到平板畫面的票一起處理。

## 22: 平板約 600 到 630 寬時，播放列沒有佇列鈕
- status: open
- from: agent

面板關著也沒有，只能從提示的「看佇列」進去。本來就有，審查第 16 條時發現。

## 23: 視窗 600 寬打開播放頁，過場途中左右各擠出 10 像素
- status: open
- from: agent

位置在 `app/lib/ui/player/player_controls.dart`。本來就有，審查第 16 條時發現。

## 24: 依賴檢查的防呆還有幾種少見寫法漏得掉
- status: open
- from: agent

`a: {version: ^0.1.0}`、`"version":`、`">= 0.1.0 < 0.2.0"` 這類寫法的 0.x 套件讀不到；`osv-scanner.toml` 寫小寫的 `[[ignoredvulns]]` 可以不附理由與到期日（讀程式判斷，沒有跑過）。現在沒有人這樣寫。

## 25: 佇列播完後再加一首歌，或打開循環，會自己開始播
- status: fixed
- from: agent

應該停著等人按播放。重現：播完最後一首，再把另一首加入佇列。Windows 每次都會；macOS 只在播放器那一層試過，也會。本來就有，票 044 審查發現。

試法：播完最後一首，再加一首歌或打開循環：都停著不出聲，按播放才開始。macOS 與 iPhone 模擬器測過，Windows 還沒。

## 26: macOS 一首播完、沒有先準備好下一首時，載入下一首會先失敗一次
- status: fixed
- from: agent

只在播放器那一層重現，每次都會；票 079 試播時也遇到一次（`ended at 0:00`），看起來是上一首的「播完」還留著。播放層遇到這種錯會自己重開一次，所以在 App 裡可能只是慢一點，沒有驗過。本來就有，票 044 審查發現。

試法：連續聽幾首，播完接下一首時不會先失敗一次再重開。macOS 與 iPhone 模擬器測過。

## 27: 3 小時的長片按下一首，約 0.7 秒才出聲
- status: open
- from: agent

目標是 0.5 秒。長片沒有整個讀完時，Windows 的播放器不會先開下一首（事實 K33），所以要等網路。票 044 審查量到 672 毫秒。

## 28: 電腦很忙時，手機播放列進度線的自動測試偶爾失敗
- status: open
- from: agent

`app/test/ui/now_playing_test.dart` 的 `the spine follows the position`：負載 56 時差了 0.0012，單獨重跑那個檔又逾時（`Cannot add event while adding stream`），之後整套跑兩次都過。票 074 合併時也有一個單元測試失敗過一次、重跑就過，當時負載超過 200，沒有留下名稱，可能是同一個。原因沒查，不清楚 App 會不會受影響。

## 29: 用滑鼠拖播放列的進度，經過按鈕時，按鈕的提示蓋住時間
- status: fixed
- from: agent
- ticket: 062

拖動時應該只看到時間泡泡，不該跳出「循環」這類提示。票 044 在 Windows 用真滑鼠試到（`docs/evidence/044/mouse.jpg` 第二張），macOS 沒試過。票 062 會動到播放列，一起修。

試法：拖播放列的進度經過循環鈕，只看到時間。macOS 上用送進 App 的滑鼠事件驗過，真滑鼠與 Windows 沒試過。

## 30: 網路回來一下又斷，之後穩定了，可能要等到約 30 秒才接著播
- status: open
- from: agent

「5 秒內接著播」和「最多每 30 秒問一次音源」撞在一起。手上的網址還沒過期時，重開其實不用問音源，可以不受 30 秒限制。票 075 審查發現。

## 31: 暫停時只有下一首在等網路，背景會一直檢查網路
- status: open
- from: agent

這首已經緩衝完、預載的下一首斷網時，暫停後仍約每 2 秒檢查一次，直到網路回來。不會問音源，只多耗一點電。票 075 審查發現。

## 32: 斷網時暫停，網路回來後按播放，中間會斷約半秒
- status: open
- from: agent

手上緩衝的播完，要重新接上才有聲音，macOS 量到 0.55 秒，可能閃一下「沒有網路」。票 075 審查發現。

## 33: 斷網時點歌，網路在約 6 秒內回來，15 秒後可能仍跳到下一首
- status: fixed
- from: agent

原本那條連線沒有自己接回來時才會遇到，暫停再播也救不了。該停在那首、網路回來就播。本來就有，票 075 審查重現；合併後馬上另外修。

試法：關掉 Wi-Fi，點一首新的歌，過一兩秒再打開 Wi-Fi。最多約 15 秒後，播的是剛才點的那首，不會跳到下一首。

還是要等約 15 秒：卡住的連線和慢的音源分不出來，太早重問會在網路正常時多打擾音源。音源真的壞掉時，每首最多問兩次，最壞約 30 秒才跳下一首。

## 34: 沒有網路時搜尋一大串標點，App 會卡住幾秒
- status: open
- from: agent

重現：斷網時在搜尋欄貼上約 12,000 個句點再搜尋，卡住約 6 秒。寫 log 前的遮蔽遇到很長的一串標點會越來越慢，位置在 `app/lib/core/redaction/redact.dart` 的 `_colonPair`。正常的搜尋字遇不到。本來就有，票 077 的安全審查發現；另外修，改的時候要用同一批語料確認沒有變少遮。

## 35: 從檔案中間開始讀時，不檢查內容是不是播放清單
- status: open
- from: agent

壞掉或惡意的插件才碰得到：內容是清單、又從中間開始讀，剩下的內容會交給播放器。沒有驗過播放器會不會照著去連別的地方。現在三個音源都不會這樣。票 077 審查發現。

## 36: Mac 調小聲或靜音後，把視窗縮到手機寬，沒有地方調回來
- status: open
- from: agent

音量維持原本的大小，把視窗拉寬就看得到喇叭鈕。不改成自動變回 100%：突然變大聲更糟。打算在 Mac 的選單列補音量。票 062 審查發現。

## 37: 首頁只用鍵盤選不了好幾首
- status: open
- from: agent

⇧↓ 只移動、⌘A 沒有作用；滑鼠選好之後，鍵盤走得到動作列。票 062 審查發現。

## 38: 連播一支很多分 P 的影片，首頁的最近播放會全是它
- status: open
- from: agent

每個分 P 現在算一首獨立的歌，各佔一格。要合併得由插件多給影片的 id。票 063 發現，那張票沒有處理。

## 39: 下一首播不了時，每次暫停再播或拖進度，都會再問一次音源
- status: fixed
- from: agent

下一首是要會員的網易雲歌曲時最容易遇到，每次兩個請求，常聽會提高被限流的機會。先準備下一首時不記得它失敗過，位置在 `app/lib/playback/playback.dart` 的 `_syncPreload`。應該記住「這首不能播」，直到輪到它為止。本來就有，票 078 審查發現。

試法：下一首是要會員的網易雲歌曲時，反覆暫停、播放，log 裡只問一次；輪到它時才再問。macOS 與 iPhone 模擬器測過，Windows 還沒。

## 40: 用鍵盤按完多選動作列後，下一次按鍵前看不到焦點在哪裡
- status: open
- from: agent

首頁用鍵盤按「加入佇列」或「×」之後，焦點回到清單，但外框要等下一次按鍵才出現。搜尋頁另有一個小的：焦點那列被取消選取後，用 Tab 走回來不會重新選到它。票 062 第三輪審查發現。

## 41: YouTube 的封面在清單上有點糊
- status: open
- from: agent

縮圖是 16:9，現在照正方形的大小解碼，少了約一半解析度。位置在 `app/lib/ui/common/cover.dart`。票 080 發現。

## 42: 電腦很忙時，log 遮蔽的速度測試會擋住提交
- status: fixed
- from: agent

`app/test/core/redaction_rules_test.dart` 有兩條把上限寫死一秒，負載高時會紅，閒的時候都過；2026-12-30 擋過三次提交。要改成和同一次跑的基準比，不看絕對時間。

試法：不用試。改成比「文字長四倍要多花幾倍時間」，電腦忙的時候也穩。

## 43: 暫停時移除正在播的那首，下一首會自己開始播
- status: fixed
- from: agent

應該換到下一首並停著。播放中移除時照舊接著播。讀程式看到的，和「沒有人按，就不自己出聲」（決定 0151）不合。

試法：暫停後移除正在播的那首：換到下一首的開頭並停著；播放中移除照舊接著播。macOS 與 iPhone 模擬器測過，Windows 還沒。

## 44: 資料庫檔裡有一格文字的位元組壞掉時，那次佇列和設定都讀不到
- status: open
- from: agent

硬碟出錯這類情況才會遇到：文字不是合法的 UTF-8 時，整批讀取就失敗，App 會說這次的佇列與進度不會保存。原檔不會被動到。歌名、封面這些原有的欄位也一樣。要改成那一格當成沒有，其他照讀。票 063 的資料審查發現。

## 45: Android 上「斷網時先播完準備好的下一首」的測試時過時不過
- status: fixed
- from: agent

八次裡約三次超過 5 秒。假 CDN 恢復時只快給 90,000 位元組，播放器先從開頭讀就用完了，之後很慢。要改 `app/integration_test/acceptance/world.dart` 的 `reconnect()`，並確認別的例子沒有因此太容易過。App 沒有錯；真的網路很慢時，從歌的中間恢復也可能超過 5 秒。數字在 `docs/evidence/078/README.md`。

票 080 又遇到一次。同一個檔的「斷網（refused）30 秒」也在完整閘門紅過一次，之後 5 次都過，原因沒抓到（`docs/evidence/080/final.txt`）。票 063 單獨跑五次紅兩次，確認是同一個原因：假 CDN 的額度被提前用完（`docs/evidence/063/gate.txt`）。

票 087 的完整閘門又紅在「斷網（refused）30 秒」，單獨重跑五次紅一次（`docs/evidence/087/gate.txt`）。這條也是假 CDN：網路回來後，播放器先開一條連線、只讀一點就跳轉另開一條，前一條已經用掉額度。

修法：網路回來後，被丟掉的連線把沒讀完的額度還回去，只改測試。Android 上那兩條各連跑 10 次、整檔 3 次全過（`docs/evidence/issue-45/`）。

## 46: 要會員的網易雲歌曲，在搜尋結果和榜上看不出來
- status: open
- from: agent

點了才知道。等帳號與存取等級（Phase 7）一起做標記。

## 47: B 站的搜尋或榜裡有一筆資料壞掉，整頁都載入失敗
- status: open
- from: agent

應該只略過那一筆。位置在 `app/plugins/bilibili/src/index.ts` 的 `toTrack` 與 `rankedTrack`。YouTube 的在票 080 改；網易雲的也要看一眼。本來就有，票 080 審查發現。

## 48: 準備下一首時短暫逾時，會記成不能播，接歌會有空檔
- status: open
- from: agent

有網路、只是音源那次連不上時，也會記住「這首現在不能播」，暫停再播不會重試，要等輪到它才問，那次接歌會停一下。只有整個沒有網路時才不記。位置在 `app/lib/playback/playback.dart` 的 `_resolveNext`。修第 39 條的審查發現。

## 49: 很快地連續換歌時，被取代的那次操作偶爾沒有結束
- status: open
- from: agent

聲音和畫面都正常，只有程式裡等它的地方會一直等。暫停、換到準備好的下一首、剛出聲就連按兩次下一首，24 次裡約有 2 到 4 次。看起來是 just_audio 被取代的載入沒有回來，沒有證實。本來就有。

## 50: YouTube 準備下一首時換過網址，前一首又剛好壞掉，會誤說 YouTube 播不了
- status: open
- from: agent

要兩件少見的事同時發生。換來的第二條網址其實可以播，但播放器重開時又用回第一條，被拒後就當成整個 YouTube 被擋，停住並提示。再按一次播放應該就好，沒有實際按過。票 080 再審發現。

## 51: 擋本機路徑的檢查有幾種寫法漏掉，也會誤擋幾種
- status: open
- from: agent

漏掉的：小寫的 `/users/`、波浪號接名稱、把斜線編碼成 HTML、橫線接起來的路徑、Windows 與 WSL 的網路路徑。這台電腦自己的使用者名稱多半還是會被另一條規則擋下。誤擋的：App 的路由 `/home/` 後面再接一段、網址裡大寫的 `/Users/` 接編號、Windows 的公用資料夾。遇到時怎麼加例外寫在 `.gitleaks.toml`。都不常見，先不修。票 082 審查發現。

## 52: 三個測試用的歌太短，電腦很忙時會時過時不過
- status: open
- from: agent

`parts_test`（兩段各 3 秒，最容易）、`preload_test`（6 秒）、`stream_refresh_test`（要在 0:01 到 0:09 之間看到時間）。App 沒有錯。票 062 的 `queue_test` 因此紅過一次，改成 30 秒再跳到結尾就好；細節在 `docs/evidence/062/report.md`。

## 53: 電腦的 DNS 壞掉時，App 只說「沒有網路」，看不出是電腦的設定
- status: open
- from: you

> 怎麼這樣

（2026-12-30，附截圖：首頁兩個榜都寫「沒有網路」，播放停在 0:00 等網路。）

查到的：那時整台 Mac 都查不到網址，直接連 IP 是通的。App 等網路、恢復後接著播，這部分沒有錯；錯在說法，看的人會以為是 App 壞了。應該分得出「沒有連線」和「連得上，但查不到網址（DNS）」，後者請人檢查 DNS、VPN 或代理。DNS 逾時現在在 log 裡也只寫成 `connectionTimeout`。位置在 `app/lib/playback/network_check.dart` 與插件請求的錯誤分類。

## 54: 網路恢復後，電腦上的首頁排行榜還是寫「沒有網路」，也沒有地方按重新整理
- status: fixed
- from: you
- ticket: 086

> 當前這個排行榜仍然顯示沒有網絡，是3小時前的，可以怎樣刷新之類的嗎

有舊榜可以顯示時，只有首頁重新出現才會再抓一次；網路恢復、切回 App 都不會抓，電腦上也沒有刷新的按鈕（手機可以下拉）。應該：網路恢復或切回 App 時自己重抓；那一行旁邊有「重試」。位置在 `app/lib/charts/charts.dart` 與 `app/lib/ui/home/home_page.dart`。

試法：關掉 Wi-Fi 打開首頁，排行榜旁邊寫「沒有網路」和「重試」；打開 Wi-Fi，幾秒內自己消失。整張榜裡有重新整理鈕。

## 55: 手機寬度有三個音源時，搜尋頁的「YouTube」篩選被排序鈕蓋住
- status: open
- from: agent
- ticket: 081

要先把那一列往左捲才點得到，選中後也不會自己捲進來。

## 56: 斷網時去問下一首，網路回來後那次才失敗，之後換歌會慢一點
- status: open
- from: agent

App 會以為是這首有問題，不再先準備它，輪到它才重新問；播得了，只是空檔變長。應該看問的當下有沒有網路，位置在 `app/lib/playback/playback.dart` 的 `_resolveNext`。重現：`waiting_test` 的「is tried again when only the network was missing」把 `answerAfter` 設成 200 毫秒。本來就有，票 080 發現；和第 48 條是同一段。

問的途中斷網也會：第二次問到了，結果被丟掉（票 084 查到）。

## 57: 三條單元測試的時限太短，電腦很忙時會紅
- status: open
- from: agent

`stream_relay_test` 的「the ranges of one read share a connection」（0.2 秒沒回應就換連線）、`waiting_test` 的「without a network the source is asked once, and one check decides」（0.1 秒就先查網路）與「is tried again when only the network was missing」（第 56 條的缺口）。單獨跑 5 次都過，數字在 `docs/evidence/080/final.txt`。

## 58: YouTube 限流的句子若中間換行會認不得，跳到下一首
- status: open
- from: agent

應該停住並提示。沒見過真的這樣回。位置在 `app/plugins/youtube/src/playability.ts`，把 `.*` 改成 `[\s\S]*`。

## 59: 佇列播完停著，播放器這時出錯，會自己重開並出聲
- status: fixed
- from: agent

票 084 的組合測試測出，只在假的播放器上重現。和決定 0151（播完就安靜）不合。位置：`playback.dart` 的 `_onBroken`，播完後 `_wantsToPlay` 還是真。

試法：只在假的播放器上能重現；測試守著播完後不自己出聲。

## 60: 斷網時連按兩次下一首，畫面是第三首，出聲的是第二首
- status: fixed
- from: agent

票 084 的組合測試測出，只在假的播放器上重現。下一首已準備好時才會，約 3 到 4 秒；有網路時只有取得網址那一下。位置：`playback.dart` 的 `_silence`。

試聽同一首歌時也會。

試法：斷網後很快連按兩次下一首，不會先聽到中間那首。真的 macOS App 上修前出聲約 6 秒，修後 0；兩下要剛好落在換歌的一瞬間，平常用手很難遇到。

## 61: 重開後清空佇列、再加回同一首，會從上次的位置播，不從頭
- status: fixed
- from: agent

票 084 的組合測試測出，只在假的播放器上重現。佇列裡同一首歌有兩格時也會。位置：`playback.dart` 的 `play`，`_resumeFrom` 只比是不是同一首歌。

試法：聽到一半關掉重開，清空佇列，再加回同一首按播放：從頭播。

## 62: 很快地拖到 A、B、再拖回 A，畫面的位置會閃到 B 再回來
- status: fixed
- from: agent

票 084 的組合測試測出，只在假的播放器上重現；最後的位置是對的。位置：`playback.dart` 的 `seek`，用「位置相同」判斷是不是最後一次拖動。

換到下一首、還在載入時來回拖也會。

試法：很快拖到前面、後面、再拖回來，進度不會閃到別的位置。

## 63: 試聽的就是佇列目前那首，重開後點它還沒出聲就關掉，再開時停在試聽的位置
- status: fixed
- from: agent

票 084 的組合測試測出，只在假的播放器上重現；應該停在開頭。位置：`queue_controller.dart` 的 `_positionToSave`，只比是不是同一首歌。

試法：重開後點佇列目前那首，還沒出聲就關掉，再開停在開頭。只在假的播放器上能重現。

## 64: 同一首歌在最近播放與榜上都選到時，動作列和選單寫的首數不一樣
- status: open
- from: agent

動作列寫列數（4 首），右鍵選單寫歌數（3 首）；加進佇列的是 3 首，沒有重複。動作列的數字來自共用的 `TrackListController.count`，要讓頁面能給自己的數字。

## 65: 連播一支多 P 影片，最近播放全是它的分 P
- status: open
- from: agent

每個分 P 是一首獨立的曲目，App 不解讀曲目的 id。要合併得由插件多給影片的 id，資料表加一個可空的欄位。

## 66: 按住進度條不放、同時視窗改大小，放開後跳到別的位置
- status: open
- from: agent

放在 60%，跳到 44% 或 57%。票 073 的審查用程式同時改大小才做得到；拖動的程式那張票沒改，沒有在改之前的版本試過。

## 67: 在側欄搜尋欄打字時把視窗縮窄，要重新點一下才能繼續打
- status: open
- from: agent

側欄收成細欄時搜尋欄失去焦點，字還在。票 073 之前就有；介面大小固定 140% 時，分界從 1200 變成 1680 寬，比較容易遇到。

## 68: 介面放大後，播放頁的大封面可能有點糊
- status: open
- from: agent

120% 時最大要 1344 像素，140% 要 1568，封面只解碼到 1080（`app/lib/ui/common/cover.dart`）。算出來的，沒有用真的封面看過。

## 69: 介面放大的實跑沒有接進自動檢查
- status: open
- from: agent

integration_test 的介面大小永遠是 100%。最大化動畫前的 `resizingTo`、固定大小時的紅綠燈位置，和 `main` 建 `FmpBinding` 那一行沒有自動測試，只能手動跑 `scale_run.py`。另外 `app/tool/perf/mac_process.dart` 開頭的註解提到不存在的 `scale_app.dart`。

## 70: 緩衝中斷網，操作幾下再點同一首，位置從 5:00 變回 0:00
- status: fixed
- from: agent

票 087 的組合測試測出，只在假的播放器上重現：緩衝中、沒有網路，依序按播放鈕、移除目前那首、拖到後面、上一首、移除目前那首、點同一首。那首還沒出過聲，應該接著 5:00 播。

試法：只在假的播放器上能重現；測試守著還沒出過聲的那首會留在 5:00。

## 71: 放開裝置鎖時出錯，包裝指令的退出碼變成 255
- status: open
- from: agent

應該照樣回被包住的指令的退出碼。只有寫檔失敗才會遇到（票 083 的審查）。

## 72: 整個音源被擋、停住之後，又去問了一次那個音源
- status: open
- from: agent

票 084 的隨機測試測出，要連續十步才會遇到，只在假的播放器上重現。重跑：`FMP_SEED=9150266 FMP_RUNS=1 flutter test test/playback/combinations/random_test.dart`。

## 73: 播放組合測試擋不住「等下一批」壞掉
- status: open
- from: agent

判斷該不該接著播時，測試直接用了 App 自己報的狀態，把等待整段拿掉也是綠的；現在只有單元測試擋著。要讓測試的模型自己算（`test/playback/combinations/operations.dart` 的 `_goesOnAfterEnd`）。

## 74: 很寬的視窗裡，按「在歌單裡找」，欄位跳到下一行
- status: open
- from: agent

視窗 2560 寬時，左欄放不下展開的欄位，找歌和排序一起換行，剛按的圓鈕不在原來的位置。位置：`playlist_view.dart` 的 `_sideHeader`。

## 75: 斷網測試抓不到「重連時白白多抓、浪費流量」
- status: open
- from: agent

第 45 條修好後，假 CDN 每次都把被丟掉的連線全額還回去，次數不限。把本機轉送改成每段多抓再丟掉，舊的假 CDN 會紅三條，新的全過。可以改成網路每次恢復只還一次，還沒試（`app/integration_test/acceptance/world.dart` 的 `giveBack`）。

「斷網比緩衝短：聲音不斷」在 Android 上也抓不到太晚重試：改成 60 秒才重試照樣過，macOS 抓得到。

## 76: 介面選英文時，首頁榜卡的榜名只剩「Music…」
- status: fixed
- from: agent

看不見的「多久前更新」佔著寬度，B 站和 YouTube 兩張看起來一樣。位置：`app/lib/ui/home/chart_shelf.dart` 的 `_title`。

## 77: 只有 YouTube 連不上時，打開它的歌單寫「沒有網路」
- status: fixed
- from: agent

首頁已經會寫是哪個音源，歌單頁還沒改。

## 78: 手機上的長字放不下：兩個音源同時連不上的那句話會截斷；字放到很大時榜卡的歌名超出一點
- status: fixed
- from: agent

前者寫成「連不上 YouTube、網…」。後者是系統字放到 1.9 倍時，兩行歌名超出列高 8。

## 79: 慢慢拖視窗的測試沒有量捷徑的高度
- status: open
- from: agent

`slow_drag_test` 每步要推進時間，高度才會動；現在量過是好的，之後改壞不會有測試擋。（這條原本還有「播放次數有一列讀不懂時，捷徑整份讀不回來」，票 064 修好了。）

## 80: YouTube 的榜和推薦歌單空著，只寫「這個音源暫時給不了排行榜」
- status: fixed
- from: you

> youtube為什麼沒有

（指 YouTube 音樂影片排行榜。）YouTube Music 在有些網路位置不提供，榜單頁只回一句說明；一般的 YouTube 沒有這個限制，搜尋不受影響。App 把它當成讀不懂，所以說「暫時」、還給「重試」。要改成說清楚原因、不再一直重試；推薦歌單同一個原因。2026-12-31 匿名問過一次確認。

## 81: 看不出每張榜差在哪，同一個音源的榜也沒排在一起
- status: fixed
- from: you

> 當前這麼多榜有什麼區別，特別是同一個平台的

六張榜的按鈕把三個音源交錯排，名字又像：「音樂區排行榜」和「音樂熱榜」都是 B 站的。

## 82: 「聽不到」看不懂是什麼意思
- status: fixed
- from: you

> 下面的聽不到是什麼意思

指音源現在不給這首歌的播放網址，可能要登入、要會員或沒有版權，音源沒說是哪一種。

## 83: Windows 上中文字粗細不一，同一個按鈕裡「重」細、「試」粗
- status: fixed
- from: agent

擁有者的截圖上看到的：英文是粗的，中文有的細有的粗。`DESIGN.md` 只寫用系統字型，Windows 上缺字時換到別的字型，粗細就對不上。

## 84: Windows 上三個自動測試沒過
- status: fixed
- from: agent

2026-12-31 第一次在 Windows 補跑：八個檔過五個，沒過的是 `app_test`、`after_the_end_test`、`stream_duration_test`，還不知道是 App 還是測試的錯；另外三個還沒跑。

2027-01-01：app_test 是那次漏帶參數；stream_duration_test 是測試的錯；after_the_end_test 測試與 App 都有錯：播完後拖回去不出聲，連拖到最尾會停住。

## 85: 資料庫檔有幾種很少見的壞法，不會自動還原
- status: open
- from: agent

正常操作碰不到。檔頭的版本號或格式欄位剛好壞掉時，每次都開不了、也不還原（分不出是壞了還是版本較新），原檔沒有動；第 18 位元組壞掉時打得開但寫不進去，沒有提示。只用 SQL 把整張表刪掉時也不還原。

## 86: 還原歌單後，畫面沒說還留著比較新的備份
- status: open
- from: agent

只有退回舊版 App、資料庫又壞掉時才會遇到：用較舊的那份還原，較新的留著，但提示沒說，更新 App 之後也不會自動改用它。另外，還原的鎖被另一個 FMP 卡住時，啟動停 5 秒，提示沒說原因。

## 87: 連移除兩首，先復原較早的那首，順序會錯
- status: open
- from: agent

應該是 a b c d，變成 a c b d。歌沒有少（`app/lib/data/playlist_store.dart` 的 `putBack`）。

## 88: 完整檢查會挑到別的項目開著的 iPhone 模擬器
- status: open
- from: agent

它挑第一台開著的。2026-12-31 發生三次，兩邊的 App 互相蓋掉，測試變紅，也打斷別人。要能指定 UDID，沒指定時只用名字屬於這個項目的，找不到就自己開，不碰別人的。位置：`app/tool/src/gate.dart` 與 `app/tool/real_run.dart`。

## 89: 換了網路位置，YouTube 音樂影片榜最多 6 小時後才出現
- status: open
- from: agent

這個地區不提供時每 6 小時才再問一次。重開 App 會馬上問，手機可以下拉；桌面沒有手動重問的地方。

## 90: 「無法播放」的原因只有滑鼠停上去才看得到
- status: open
- from: agent

只用鍵盤，或在手機上，看不到原因；螢幕閱讀器讀得到。整張都不能播時，標頭會寫。

## 91: 手機的系統字放到很大時，迷你播放器與底部導覽的字超出
- status: open
- from: agent

放到 1.9 倍時迷你播放器第二行超出 12；2.4 倍以上時底部導覽的字也超出。票 088 之前就這樣。

## 92: log 換檔的測試偶爾會紅
- status: open
- from: agent

`test/core/log_test.dart` 的「a file that grows past the limit while running is rotated」，2026-12-31 整批跑時紅過一次（三個 log 檔都是空的），單獨重跑沒有重現，原因沒查。

## 93: 播放頁右上角只有「佇列」是文字，旁邊都是圖示
- status: fixed
- from: you

> 感覺怪怪的，特別是右上角那個佇列與其他格格不入，只有他是中文

（Mac 試用版，2560 寬的播放頁。）旁邊的 ✓ 與 ⋯ 是圓的圖示鈕。`DESIGN.md` 第 5 節原本定「歌詞｜佇列」兩段文字切換，歌詞還沒做，只剩一段。位置：`app/lib/ui/player/player_page.dart` 的 `_QueueToggle`。

## 94: 臨時播放的歌按「＋」加進佇列後，再按 ✓ 拿不掉
- status: fixed
- from: you

> 已經添加到了佇列中的無法再次點擊來移除

位置：`app/lib/ui/queue/now_block.dart` 的 `KeepButton`。播放頁和右側面板都用它。

## 95: 播放頁的音量滑桿打開時蓋住曲名
- status: fixed
- from: you

> 當前我在想這個音量條放到icon的左邊會不會更好

播放頁裡，喇叭左邊到音源膠囊之間是空的。[決定 0162](decisions/0162-volume-slider-floats-above-the-bar.md) 只比過播放列上的樣子。

## 96: 視窗縮窄時，搜尋頁的篩選列放不下，排序鈕被切掉
- status: open
- from: agent
- ticket: 065

搜尋頁只剩約 484 寬、三個音源都有時，右邊超出 46（`app/lib/ui/search/search_parts.dart` 的 `SearchFilterBar`，表格那種排法不能橫捲）。2027-01-01 macOS 的整合測試有四個因此沒過，同一個 commit 重跑、視窗 800 寬時都過；沒過的那次視窗為什麼比較窄沒查到。

## 97: 按 ✓ 拿掉被打斷的那首，再按下一首會停在前一首的開頭
- status: open
- from: agent

用「＋」加過的歌輪到播放時，又從搜尋臨時播放同一首，按 ✓ 拿掉的是被打斷的那一筆；它是佇列最後一首時才會遇到。沒有拿掉別的歌。

## 98: 播放頁按 Tab 的順序和看到的不一樣
- status: open
- from: agent
- ticket: 065

1280 寬：佇列標題之後先到隨機，再到音源、上一首；喇叭在循環之後。

## 99: 播放頁的視窗突然縮窄，約半秒內喇叭點不到
- status: open
- from: agent

從 1280 縮到 600，左欄還在滑動時。三次遇到一次，之後正常。

## 100: 播完後同一瞬間連送多次「拖到最尾」，會從頭重播（Windows）
- status: open
- from: agent

正常操作碰不到：間隔 10 毫秒以上都正常。推測是前一次的 play 排在後面的 seek 之後，media_kit 又記成播完，play 會跳回開頭。位置：`app/lib/playback/backends/media_kit_backend.dart` 的 `seek`。

## 101: 拖到最尾的同一瞬間換歌，按播放前的進度停在上一首的結尾
- status: open
- from: agent

一播放就正確，間隔 120 毫秒以上沒有。只在後端量到，畫面上看不看得到沒有試。同一個檔的 `seek`：一般那條路沒有比對是不是還是同一首。

## 102: 「沒有網路時只問音源一次」的測試偶爾會紅
- status: open
- from: agent

`waiting_test` 的「without a network the source is asked once」，2027-01-01 整批跑時紅過一次，當時同時有別的測試在跑；單獨 3 次與之後整批都過，原因沒查。
