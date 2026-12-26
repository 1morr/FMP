---
status: dropped
phase: 2
feature: 驗收
needs: [015, 016, 017, 018, 019, 023, 025, 026, 028, 029, 030, 031, 032, 033, 034, 035, 037, 038, 040, 020, 021, 022, 024, 027, 036, 039, 041, 042, 043, 044]
---
# M1 驗收與封存

現在：播放核心在 macOS、iOS、Android 驗過，Windows 有回歸還沒修，擁有者也還沒親手試。
做完：四個平台的播放與背景播放都由擁有者試過，可以在這個底子上換新 UI。

## Request

（舊流程沒有留下用戶的原話。）

## Done when

- [ ] 四個平台搜尋 B 站並播放一首、按下一首、臨時播放一組分 P 再回到佇列，聲音與進度都正常。
- [ ] 四個平台在背景繼續播，系統的播放、暫停、上一首、下一首有作用。
- [ ] Windows 補驗跑完：完整閘門含 Windows 綠，跳過期間各票記的「Windows 跳過」項目補跑。
- [ ] 擁有者照 [`docs/specs/m1.md`](../specs/m1.md)〈使用者試〉試過播放與背景播放的項目，說可以了。

## Notes

- 2026-12-25 轉換時改寫 Done when：照舊設計稿比對的項目停做（UI 重做），舊流程的封存步驟沒有了。原本的在〈原本的驗收〉。
- 舊編號：M1 票 20
- 舊票要先讀的：`docs/agents/milestone.md`〈驗收票〉；spec〈驗收〉；`python3 scripts/ticket_notes.py m1`
- 舊票的 Blocked by：01–19、05b、05c、05d、06b、08b、16b、18b、19b、19c、19d、19e
- 2026-12-27 不做了（擁有者同意）：播放與背景播放的試用併進票 067，Windows 補驗併進票 044。

## 原本的驗收

- [ ] 從 M1 開工的 commit 起跑過 `mattpocock-skills:code-review` 與 `git log --first-parent` 偏差對帳，發現都歸了位。
- [ ] spec〈驗收〉的 Agent 驗每一條都有證據；乾淨的 checkout 跑完整閘門綠燈。
- [ ] Windows 補驗（2026-11-18 擁有者定暫時跳過所有 Windows，`docs/decisions.md`）：擁有者說 winpc 恢復後，完整閘門含 Windows 綠，並補跑跳過期間各票的 Windows 實跑：票 10 的 `persist_run`／`restore_run`、票 11 的重新解析，以及之後各票 Comments 裡記「Windows 跳過」的項目（`python3 scripts/ticket_notes.py m1` 搜「Windows 跳過」）。
- [ ] 擁有者照 spec〈使用者試〉試過並說可以了（或委託代測，記在 `docs/decisions.md`），且本段所有 `（Agent 定）` 決策皆已追認並寫回對應文件。
- [ ] `docs/archive/M1.md` 建好，`docs_moved_lines.py` 印「遺失 0」，`CHANGELOG.md` 已更新；roadmap、progress.md 照〈驗收票〉改好。

## 舊流程的紀錄

### 2026-11-20 第一個 session（協調者開；做到驗收步驟 1–3，Windows 補驗卡在票 19e）

code-review（`b70b6e0d..e13a1b5c`，兩軸）：

- Spec 軸：沒有大塊漏做。缺的兩項：「臨時播放 × 隨機／列表循環」的組合沒有測試，已補三條（`queue_controller_test`）；WBI 的 fixture 比對沒有票接，進 roadmap〈不排里程碑〉。票與票之間的縫：佇列重開後曲目少網址、播放數、分 P 數，擁有者定延到 M3；系統媒體控制用縮圖，擁有者定改大封面，已改。佇列空狀態的「打開音樂庫」與說明裡的歌單，擁有者定先拿掉，已改。
- Standards 軸：選單與確認框沒走 `PreservedDialogRoute`，減少動態效果時淡入被縮成 5%，已改並補測試。其餘是判斷題（搜尋與排行榜重複的載入邏輯、錯誤原因 switch 三份、曲目列重複、`ui/common` 反向依賴 `ui/shell` 等），進 roadmap〈不排里程碑〉。
- 各票 Comments 未處理的發現：逐條歸到 roadmap 的 M1.5、M3、M5 與〈不排里程碑〉（標「M1 驗收」）；票 04「輕量」說明由擁有者定新句，已改；票 04 的折射強弱、票 13 模擬器驗不到的項目併進擁有者試用清單。`等使用者：` 沒有沒收掉的題。

Agent 驗（macOS、iOS、Android 的證據在各票；這裡只記驗收時補的與缺的）：

- 隨機、循環、臨時播放對 brief §6：`app/test/domain/play_modes_test.dart` 每個 group 引一點，臨時播放在 `queue_controller_test`；組合本輪補齊。四平台實跑讀回佇列頁在票 07、08、09（含 Windows）。
- ADR 0039 四項與 ARCHITECTURE〈依賴規則〉兩條都在。雙向變異本輪重做：`domain/queue.dart` 加 `import 'package:flutter/foundation.dart'` → `flutterInDomain` 紅；`ui/home/home_page.dart` 讀 `defaultTargetPlatform` → `targetPlatformOutsidePlatform` 紅；還原後 48 條全綠。
- 預載目標（票 12：中途按下一首 ≤ 500 ms、播完接下一首 ≤ 300 ms）：macOS、iOS、Android 達標，數字在 `docs/research/next-time-2026-11-18.md`；Windows 沒量（卡 19e）。
- 截圖對稿：本輪補 Windows 的寬版與中寬度（下面）；設定頁沒有 Android 截圖、佇列頁沒有明寫中寬度的對稿紀錄，試用時一起看。
- 乾淨的 checkout（`e10868f5`，臨時 worktree）跑 `dart run tool/check.dart --skip-windows`：quick 八步、`build android`、iOS 與 Android 各 7 個 integration_test、`plugin bundles` 綠。`build ios` 紅在下載 sqlite3 的 iOS 模擬器預編譯檔時 TLS 握手中斷（同一輪 iOS 的 integration_test 重建後都綠）；macOS 的建置、原生測試與 7 個 integration_test 全紅，原因是那個 checkout 放在 `/tmp`（`/private/tmp` 的符號連結）底下，Xcode 的 VFS overlay 與 codesign 拿到兩種路徑對不上（`objective_c.framework: No such file`、`Virtual filesystem overlay file … not found`），不是產品問題。19e 合併後重跑時，乾淨的 checkout 放在不經符號連結的路徑；不帶 `--skip-windows` 的完整閘門也在那時跑。

Windows 補驗（winpc 恢復，2026-11-20）：

- 實跑驅動在 Windows 接上 `resize`，`*_states_run` 的桌面寬度改成 macOS 與 Windows 都跑。8 個不聯網的 states 情境在 Windows 全綠、截圖沒有空白：`search_states_run`、`search_parts_states_run`、`player_states_run`、`track_info_states_run`、`home_states_run`、`settings_states_run`、`empty_states_run`、`motion_states_run`（寬版 1280×800 與中寬度 960×720，深淺色）。
- 閘門的 integration_test 在 Windows：`app_test`、`queue_test` 綠；`search_and_play_test`、`stream_refresh_test`、`preload_test`、`parts_test`、`stream_duration_test` 紅，`persist_run` 播第一首、預載下一首的同一秒 `fmp.exe` 崩潰（`ucrtbase.dll` 0xc0000005）。開修復票 19e，細節在那張票。
- 真實 B 站請求（上限 8 次匿名動作）：用了 3 次（`persist_run` 的排行榜 1、搜尋 1，`restore_run` 開 App 抓曲目資訊 1），底下另有 2 次 playurl、1 次 pagelist、1 次播放數查詢；沒有 412 或風控回應。`next_time_run` 在建置中就停掉，沒有發出請求。剩 5 次留給 19e 之後。
- winpc 在 20:52 又藍屏一次（0x3B），第一次建置因此中斷；`search_states_run`、`settings_states_run` 第一次紅在 MSB8066（〈其他已知怪癖〉的 Dart 當掉），重跑綠。
- 19e 之後還要做的 Windows 補驗：`persist_run` 接 `restore_run`（票 10）；`refresh_run` 的 log 項目（票 11 ①②④⑤，閘門的 `stream_refresh_test` 會先蓋到 403 的分類）；`next_time_run` 量預載後的切歌時間（票 12）；SMTC 打開 `FMP_WINDOWS_SMTC` 編譯與實跑（票 13 的七步）；`parts_run` 或閘門的 `parts_test`（票 15）；真滑鼠的 `capsule_hover_run`（票 16）與標題列四顆鈕（票 19c），先問擁有者；搜尋欄的 Tab 與 Shift+F10（票 19b）要真的按鍵。

接手：19e 做完後，新 session 接著做這張：先跑上面「19e 之後還要做的 Windows 補驗」與不帶 `--skip-windows` 的完整閘門，再把試用清單給擁有者（四平台一起試，2026-11-20 擁有者定）。試用清單除了 spec〈使用者試〉四項，加：親耳聽 TalkBack 唸一輪底部分頁與迷你播放器（票 19b）、玻璃折射看起來夠不夠（票 04）、iOS 鎖屏與控制中心的 Now Playing、中斷、真機 Android 暫停後續播（票 13，沒有實機就記沒試）、設定頁在 Android、佇列頁在中寬度的樣子、大封面在鎖屏與媒體浮層的樣子。
Session 紀錄：2026-11-20 驗收步驟 1–3：code-review 兩軸、發現歸位、補四項修正；Windows 補驗 8 個 states 情境綠，播放回歸開票 19e
變更：Changed｜系統媒體控制｜鎖屏、控制中心與 Windows 媒體浮層的封面改用大圖
變更：Changed｜佇列｜佇列是空的時只剩「去搜尋」，說明不再提還沒有的歌單
變更：Changed｜設定｜「玻璃效果 › 輕量」的說明改成「只有模糊，沒有折射」
變更：Fixed｜選單與對話框｜開了「減少動態效果」時，選單與確認框照樣淡入淡出，不會突然跳出
