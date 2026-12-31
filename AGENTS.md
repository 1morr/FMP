# FMP

Flutter 音樂播放器，音源是 Bilibili、YouTube、網易雲音樂。新版從零重做；根目錄的舊版凍結，只收緊急修正。

## 動手前先讀

- 做事的方法：`docs/WORKFLOW.md`。現況與下一步：`docs/STATUS.md`。票：`docs/tickets/`。
- 畫面長什麼樣：根目錄的 `DESIGN.md`，外觀以它為準。它沒寫到的行為才查 `docs/design/DESIGN.md`（2026-11 的舊稿，外觀已經作廢；程式碼註解裡的 `docs/design/*.html` 也是）。
- 模組怎麼分、誰能依賴誰：`docs/ARCHITECTURE.md`。產品要做什麼：`docs/design-brief.md`，產品方向衝突時以它為準。命名用 `GLOSSARY.md` 的詞。
- 建置、在各平台實跑、閘門的前置條件：`docs/development.md`。
- 只讀票列的和這次用得上的章節，不必整份讀完。

## 啟動與檢查

- 打開新版（macOS，在 `app/` 裡）：`flutter pub get`、`dart run build_runner build`、`dart run slang`、`flutter run -d macos`。
- 快速檢查：在 `app/` 跑 `dart run tool/check.dart --quick`。四平台完整檢查：`dart run tool/check.dart`（Windows 測試機不能用時加 `--skip-windows`）。
- 只查文件：`python3 scripts/docs_check.py`。

## 改了程式碼的 commit

- 照票做的，由合併 commit 帶 `Ticket: NNN`。沒有票的小改動，訊息結尾加一行 `Evidence: <命令> -> <結果>`。只改文件不用。
- 標題照 Conventional Commits，`.githooks/commit-msg` 會擋；格式在 `docs/development.md`〈Commit message〉。

## 目錄

| 路徑 | 內容 |
| --- | --- |
| `app/` | 新版，獨立的 Flutter 套件，內部目錄照 `docs/ARCHITECTURE.md`〈目錄結構〉；指令都在 `app/` 裡跑，閘門是 `dart run tool/check.dart`（完整版，四平台；前置條件見 docs/development.md〈開發環境與閘門〉），pre-commit 跑其中的 `--quick`；改 drift 資料庫的 schema 照 `docs/ARCHITECTURE.md`〈測試策略〉（`dart run drift_dev make-migrations`，閘門會比對快照）；錄製插件契約測試的 fixture、跑 `live` 冒煙測試也照那一節 |
| `.githooks/` | `pre-commit`、`commit-msg`，各跑什麼見 docs/development.md〈開發環境與閘門〉〈Commit message〉。clone 或新 worktree 後執行一次 `git config core.hooksPath .githooks` 啟用 |
| `lib/`、`test/`、`tool/`、`android/`、`windows/`、`assets/`、根目錄 `pubspec.yaml` | 舊版，凍結；規則在 `lib/AGENTS.md` |
| `docs/` | 新版的文件，索引在 `README.md` 末尾；`docs/legacy/` 是舊版的 |
| `scripts/` | 文件檢查 `docs_check.py`、commit message 檢查與它的測試（`app/` 的快速閘門會跑，要 Python 3）；設計實驗在 `scripts/experiments/` |
| `.github/workflows/` | `ci.yml`、`release.yml` 都屬於舊版 |
| `.claude/skills/` | `verify-legacy-on-device`：舊版緊急修正的實機驗證；`apple-design`：UI 設計與審查 |

## 事實與查證

- 三個音源的端點、參數、簽名與風控行為，Flutter、套件與各平台框架的行為，只信兩處：`docs/research/facts-*.md` 的〈事實〉段，以及現查（context7、官方文件）。沒寫的先查再用，查到的補進對應主題的檔，給編號、附來源；新開的檔加進 `docs/RESEARCH.md`。
- 程式碼、測試與註解要指向文件時，引決定編號或事實編號，不引章節號，節才能搬動。註解裡的「ADR 0038」就是 `docs/decisions/0038-…`；「票 19e」是舊票號，對照在 `docs/archive/ticket-numbers.md`。
- 現況以指令與原始碼為準（`git log`、`git status`、測試輸出），查證程式碼現況附 `檔案:行`。
- 發現文件或決定與程式碼不符時，單獨列出「文件與程式對不上」詢問擁有者修哪邊，不自行挑一邊當真。

## 公開 repo 與擁有者的帳號

repo 是公開的。commit、文件、票、fixture、log 摘錄與截圖：

- 不含個人資訊：使用者名稱、email、手機號、帳號名稱、私人歌單的內容。音源上公開內容的作者名稱與標題（例如匿名搜尋結果裡的 UP 主名稱）不算，可以保留。
- cookie、token、簽名網址、API key 的值寫成 `***`。用公開值算出、只對單次請求有效的請求簽名（例如 B 站 WBI 的 `w_rid`）不算，照原樣保留；簽名網址裡純時間戳的有效期參數（`deadline`、`expire` 這類）也不算，照原樣保留，簽名與其他值照樣遮。
- 本機路徑用代稱：`<資料目錄>`、`<暫存目錄>`、`<repo>`。
- 不寫 Apple Team ID、裝置 UDID、裝置名稱；簽名設定放 gitignore 的本機檔。

擁有者的帳號：

- 登入由擁有者自己掃 QR 或輸入密碼；agent 只看結果，不輸入、不讀取、不轉述密碼、cookie 值或 token。鑰匙圈與系統授權視窗留給擁有者按。
- 需要擁有者在場的步驟（登入、寫入遠端）開工前先約時間，做到那一步停下等。
- 用真實帳號連線只做最少的操作（搜尋一次、播放一首），不批次、不迴圈：頻繁操作會讓帳號被風控。
- 寫入遠端（歌單、收藏）只動擁有者指定的測試歌單，加入、移除各一次；其他寫入當次問過擁有者才做。

## 舊版

- 凍結：只收緊急修正，不加功能。改舊版前讀 `lib/AGENTS.md`（Claude Code 只在讀到 `lib/` 底下的檔案時才自動載入它，只改 `test/` 等路徑時要自己打開）。
- 平常不跑舊版的檢查。只有改舊版時才手動跑它的 CI（`gh workflow run ci.yml`），那一次要綠；發版是 `release.yml`（`v*` tag）。實機驗證用 `verify-legacy-on-device`。

## Issues

GitHub `1morr/FMP` 的 issue 收外部回報，用 `gh` 處理；工作用的票在 `docs/tickets/`。標題與內文用繁體中文（台灣／香港用語），識別符、log、commit、分支與 label 名稱維持英文。

## 踩過的坑

- 完整檢查會挑第一台開著的 iPhone 模擬器。別的項目也開著模擬器時，會跑到它那台上：先自己指定 `flutter test <檔> -d <udid>`。
- 同時開著兩個 FMP Dev（例如 Release 與 Debug 版），實跑驅動會卡在調整視窗那一步。跑之前先關掉另一個：這台 Mac 上擁有者開著的 FMP Dev 可以直接關，不用問（擁有者 2027-01-01 定），用 `osascript -e 'quit app id "com.personal.fmp.dev"'` 正常結束，佇列與進度才存得到。別的 worktree 正在實跑的不要關。
- macOS 的實跑與 integration_test：視窗被別的視窗完全蓋住時，macOS 停止更新它的畫面，測試就一直等下一幀、不會失敗也不會結束（2026-12-25 查到）。跑的時候視窗要露出一角。
- worktree 偶爾留下空的 `index.lock`，commit 與合併會直接失敗（2026-12-30 遇到多次，原因沒查到）。先用 `lsof` 與 `ps` 確認沒有 git 在用，再移開自己那個 worktree 的。
- 各平台的怪癖在 `docs/development.md`〈其他已知怪癖〉。
