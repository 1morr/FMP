# 併 main（含 063）進票 073

併的是 main 的 `0f3692dc`，合併 commit 是 `8fa224ea`。git 沒有報衝突，七個檔自動合併：三個語言檔、`app/lib/main.dart`、`app/lib/ui/common/cover_shelf.dart`、`app/lib/ui/home/chart_section.dart`、`app/tool/perf/main.dart`。

## 手動改的

| 檔案 | 改了什麼 | 為什麼 |
| --- | --- | --- |
| `app/lib/ui/home/recent_section.dart` | 算欄數時先扣 `InterfaceScale.slackOf(context)` | 063 新增的「最近播放」和排行榜用同一條欄數規則，但沒有扣掉分級放大多出來的寬度。慢慢拖視窗、面板寬 348 時，欄數會 2→3→2→3 |
| `app/test/interface_scale/slow_drag_test.dart` | 也看「最近播放」的欄數，加一個面板寬 348 的案例 | 預設的面板寬度剛好避開那個位置，測不出來。修正前這個案例紅：`2@1600, 3@1661, 2@1664, 3@1669` |
| `app/integration_test/app_test.dart` | `app.main()` 改成 `app.runFmp()` | `main()` 會先建 App 自己的 binding，和測試的撞在一起。`main()` 是這張票在 `ea91e299` 改的，不是合併造成的 |

## 看過、沒有改的

- `app/lib/ui/common/track_row.dart` 的 `wideFrom`（760）也是寬度分界，沒有扣。會放大的視窗裡，現在每一列都分在兩欄以上或面板裡，到不了 760。以後有整頁寬的清單時要扣。
- 還有五條沒換成 `Hairline` 的 0.5 細線，都在手機寬度的版面，那裡不會放大。
- 給擁有者比較用的「完全連續」版只在建置時改常數，沒有進過 repo；`app/build/trial/` 已經刪掉。
