---
status: dropped
phase: 4
feature: UI 重新設計
needs: 058
---
# 選單、手機彈出面板與提示換成新玻璃

現在：選單、從底部升起的面板、提示和確認框還是舊的厚玻璃，直接淡入；玻璃按鈕按下去沒有變形。
做完：它們和播放列同一種玻璃，從按鈕的位置長出來，按下玻璃按鈕會微微變形。

## Request
> 好，都照建議

（同意 2026-12-26 的六張票單：播放頁、選單與提示、手機首頁與底部列、佇列與搜尋、設定頁、總驗收。）

## Done when
- 桌面在封面上按右鍵：選單透得出底下的顏色、邊緣有折射，字看得清楚（全白與全黑的封面上對比都至少 4.5）。
- 選單從按下的位置長出來，手機的面板從底部升起；開了「減少動態效果」時直接出現。
- 按住播放列、手機底部列與圓鈕：放大一點、朝手指的方向微微移動，放開彈回來；捲動時不會變形。
- 設定的「玻璃效果」三個選項對選單、面板、提示、確認框都有作用。
- 快速連點、選單開到一半就關掉、同時跳出提示：不會卡住或留下殘影。
- 播放頁和手機的面板開到一半就收起：從當下的大小平順地退回去，不會先跳到很小。
- 手機往下拉收起播放頁：縮回播放列的途中，頂端不露出一條空白底色。

## Approach
1. 把玻璃元件的 `thick` 這一種改成會折射，參數照 `DESIGN.md` 6.1。
2. 選單用同一條彈性曲線從按鈕的位置縮放出來，面板從底部滑上來。
3. 按下的變形用 `liquid_glass_easy` 的 `touch.flex`。
4. 在 macOS 與 iPhone 模擬器量開關選單的幀時間，和改之前比。

## References
- [`DESIGN.md`](../../DESIGN.md)：定案的樣子；`docs/evidence/049/draft-*.jpg` 是樣稿的截圖（圖上的長方形封面改用正方形）。
- `DESIGN.md` 6.1、6.2、第 8 節。
- `docs/evidence/049/README.md`：播放列與側欄在 Flutter 上的實際參數怎麼換算。

## Notes
- 2026-12-26 併進票 062 與 066（擁有者同意階段 1 的票單）。
- 範圍：`app/lib/app/glass/`、`app/lib/ui/common/glass_menu.dart`、`confirm_dialog.dart`、`app/lib/ui/toast/`、手機的 sheet。內容與項目不變。
- 每個會變化的狀態都有過渡（`docs/WORKFLOW.md`〈畫面怎麼定〉）。

- 從票 052 的審查併進來：`PlayerReveal`（`app/lib/ui/player/player_transition.dart`）與 `showBottomSheetRoute`（`app/lib/ui/common/motion.dart`）在 build 裡建立 `CurvedAnimation` 又不釋放，開到一半反轉時曲線會換掉，畫面跳一格；`app_shell.dart` 已有正確的寫法。下拉收起的空白在 `player_swipe.dart`。

## Evidence
