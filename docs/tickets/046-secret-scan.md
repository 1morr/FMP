---
status: review
phase: 5
feature: 開發閘門
---
# 密鑰掃描

現在：不小心把 token 或 cookie 提交進公開的 repo，沒有東西會擋。
做完：提交的那一刻就被擋下。

repo 是公開的，token、cookie、密碼一旦 commit 進去就等於外流。用 gitleaks 在每次 commit 前掃 staged 的改動（含只改舊版的 commit），完整閘門再掃一次整個工作樹。`.githooks/pre-commit` 現在只改舊版時會提早結束，掃描要放在那之前。fixture 裡照 `AGENTS.md`〈公開 repo〉遮成 `***` 的值、公開的請求簽名不該被當成密鑰；誤報用 gitleaks 的設定檔排除，不關掉整條規則。

## Request

> 好，都照建議

（2026-12-26 同意插到票 061 之前，做好之前不 push。）

## Done when

- [ ] `.githooks/pre-commit` 每次 commit 都跑 gitleaks；staged 一個假的 token 時 commit 被擋，拿掉後放行。
- [ ] `dart run tool/check.dart` 完整版多一步密鑰掃描，現在的 repo 上是綠的。
- [ ] 還沒 push 的提交（`origin/main..main`）逐個掃過一次，結果寫進證據；掃到真的密鑰就停下來說，不自己改歷史。
- [ ] 找不到 gitleaks 時，hook 與閘門都失敗並印出安裝指令。
- [ ] 三個音源的登入憑證也擋得住：`SESSDATA`、`bili_jct`、`MUSIC_U`、`__csrf`（`Cookie:` 標頭、JSON、程式裡的常數三種寫法）、Google 的 `ya29.` token、B 站簽名串流網址的 `upsig`。repo 裡現有的假值與 `***` 照樣放行。
- [ ] `docs/development.md`〈閘門〉的「密鑰掃描」換成指令或設定檔，「環境」記 gitleaks 版本。
- [ ] 全部檢查綠燈（`dart run tool/check.dart` 完整版）。

## Notes

- 舊編號：gates 票 01
- 舊票要先讀的：spec〈共同規則〉；docs/development.md〈閘門〉〈開發環境與閘門〉
- 2026-12-26 審查量到：gitleaks 的預設規則抓不到 B 站與網易的登入 cookie，而它們正是這個項目最可能外流的東西，所以 Done when 補一項，用 `.gitleaks.toml` 的自訂規則做。
- 2026-12-26 第二輪審查打回：`--verbose` 印出命中那一行的前後文，同一行的其他憑證會跟著露出片段。改成只印規則、檔案、行號，不印內容。
