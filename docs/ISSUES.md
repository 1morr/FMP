# Issues

已經知道哪裡不對的都在這裡；還不知道行不行的在 `docs/STATUS.md` 的 `## Unverified`。

## 1: Windows 上播放時間不前進，預載下一首會崩潰
- status: open
- from: agent
- ticket: 044

2026-11-20 在測試機上看到。播放核心之後重寫過，還沒在 Windows 重跑，先看現象還在不在。

## 2: 試聽時「接下來」的第一首拖不動，別的歌放上去會閃到它下面
- status: open
- from: you
- ticket: 074

> 當前臨時播放時，接下來播放的第一個歌曲即之前在播放的那個歌曲無法被拖動，還有我拖動下方可以拖動的歌曲到這個歌曲上面時會停一下之後就閃去這個歌曲下面了，動畫有問題。

## 3: 試聽到一半關掉再開，正在試聽的歌不見了
- status: open
- from: you
- ticket: 074

> 另外當前臨時播放時，程序重啟了之後那個臨時播放的就沒有了，合理嗎這個

## 4: 斷網約 20 秒就跳到下一首，按「重試」從頭播
- status: open
- from: agent
- ticket: 075

從程式看出來的，還沒有實際斷網重現；票 075 先重現再修。

## 5: 5K 全螢幕捲動首頁，GPU 吃到 24.1%
- status: open
- from: agent
- ticket: 072

門檻是 12%。只量過一次，沒有掉格，原因還沒查。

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
- status: open
- from: agent

在 `app/osv-scanner.toml` 寫 `[[PackageOverrides]]` 加 `ignore = true`，有漏洞的套件照樣過，`dependency_audit_gate_test.dart` 也不會紅。現在設定檔沒有任何忽略。修法：測試禁止這種寫法。票 047 審查發現。

## 13: 新加的 0.x 套件用多行寫法時，忘了排除在更新群組外，測試不會提醒
- status: open
- from: agent

`dependabot_config_test.dart` 只認 `rxdart: ^0.28.0` 這種單行版本，`version:` 寫在下一行就讀不到。現在沒有依賴這樣寫。票 047 審查發現。

## 14: 播完一組分 P 的自動測試偶爾失敗
- status: open
- from: agent

`app/integration_test/parts_test.dart` 第 243 行，在 macOS 單獨跑三次會失敗一次，票 076 改之前的程式也一樣。原因沒查：可能是測試等得不夠，也可能是播放真的偶爾接不上。

## 15: Windows 和 Android 上，有些 B 站的歌搜得到卻播不出聲音
- status: open
- from: agent
- ticket: 044

2026-12-29 在 Windows 用真的 B 站試到，兩首都這樣，伺服器回 403；在 Mac 上用同一個網址重現了。B 站用的 Akamai CDN 拒絕一次要太大的範圍，App 在這兩個平台會一次要到檔尾，要改成分段要。macOS 與 iOS 不受影響。

## 16: 視窗約 760 寬、佇列面板開著時，播放列的內容擠出邊界
- status: open
- from: agent

寬 600 到 640 時按佇列鈕，過場中也會溢出最多 9.5 像素，`queue_test` 因此失敗過。超出 7 到 22 像素，位置在 `app/lib/ui/now_playing/transport_bar.dart`。票 074 審查發現，那張票沒有改到它；沒有在之前的版本上重跑。

## 17: 只用鍵盤選到「接下來」第一首時，焦點外框只剩下緣
- status: open
- from: agent

上緣和左右被清單切掉。票 074 審查發現，那張票沒有改到外框。

## 18: 連換 300 首歌的記憶體檢查會隨機過或不過
- status: open
- from: agent

`dart run tool/perf.dart` 的這一項，同一個版本量出來從 -28.6 到 +29.4 MB，靜止時就會跳 40 到 80 MB，門檻卻是 30 MB。現在這個數字證明不了有沒有漏記憶體，要換量法。票 074 審查量到。

## 19: 選單開著時由程式換頁，選單會留在新頁上，Esc 關不掉
- status: open
- from: agent

選單開著時滑鼠和 ⌘, 都換不了頁，沒找到正常操作碰得到的路。票 076 審查發現，改之前就有。

## 20: 打開 App 的瞬間剛好讀不到佇列，佇列會先備份再被清空
- status: open
- from: agent

資料庫暫時忙線（例如 `SQLITE_BUSY`）和資料真的壞掉走同一條路：`app/lib/app/storage.dart` 把資料庫另存一份，再清掉佇列。備份還在，但畫面上佇列是空的。應該先重試，確定壞了才清。本來就有，票 074 的資料檢查發現。
