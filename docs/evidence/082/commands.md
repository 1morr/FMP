# 票 082 的證據

驗證的 commit：`588e64cd`（macOS，gitleaks 8.30.1）。這台電腦的使用者名稱只在執行時讀，下面沒有它。

## 做法

在這個 worktree 真的 `git add` 加 `git commit`（hook 是 `.githooks/pre-commit`），假名字的路徑與本機名稱都在執行時接起來；再直接跑完整閘門的 `secret scan (gitleaks)` 那一步（`secretScanStep` 加 `gateShell`）。探針檔跑完即刪。

「word containing the name」那一項寫進的是：名稱前面黏一個 `p`、代稱 `<repo>`、示範寫法 `/Users/<name>`。

## 單元測試與快速閘門

- `flutter test test/tool/pre_commit_hook_test.dart test/tool/secret_scan_gate_test.dart`：改之前 15 條紅，改之後全過。
- `dart run tool/check.dart --quick`（commit `588e64cd` 時由 pre-commit 跑）：2134 過、2 跳過，各步 `ok`。

## 輸出

```text
## macOS home path (docs only) -> docs/evidence/082/probe.md

local-home-path docs/evidence/082/probe.md:2
pre-commit: gitleaks 沒過（上面列了檔案、行號、規則）。真的密鑰：拿掉它；本機路徑、使用者名稱（local-*）：改成代稱；誤報：在 .gitleaks.toml 加一條最小的排除
git commit exit 1

## Linux home path (scripts only) -> scripts/probe.sh

local-home-path scripts/probe.sh:2
pre-commit: gitleaks 沒過（上面列了檔案、行號、規則）。真的密鑰：拿掉它；本機路徑、使用者名稱（local-*）：改成代稱；誤報：在 .gitleaks.toml 加一條最小的排除
git commit exit 1

## Windows home path (code) -> app/lib/probe.txt

local-home-path-windows app/lib/probe.txt:2
pre-commit: gitleaks 沒過（上面列了檔案、行號、規則）。真的密鑰：拿掉它；本機路徑、使用者名稱（local-*）：改成代稱；誤報：在 .gitleaks.toml 加一條最小的排除
git commit exit 1

## this computer user name alone -> docs/evidence/082/probe.md

local-user-name docs/evidence/082/probe.md:2
pre-commit: gitleaks 沒過（上面列了檔案、行號、規則）。真的密鑰：拿掉它；本機路徑、使用者名稱（local-*）：改成代稱；誤報：在 .gitleaks.toml 加一條最小的排除
git commit exit 1

## word containing the name, placeholders (staged scan only) -> exit 0

## full gate scan step, whole work tree

==> secret scan (gitleaks)
12:54PM INF scanned ~16753080 bytes (16.75 MB) in 2.5s
12:54PM INF no leaks found


ok   secret scan (gitleaks)
## full gate scan step, untracked file with a path

==> secret scan (gitleaks)
12:54PM INF scanned ~16753098 bytes (16.75 MB) in 2.59s
12:54PM WRN leaks found: 1

local-home-path docs/evidence/082/probe.md:1

FAIL secret scan (gitleaks)
```

## 審查打回後的修正

名稱與路徑前面緊貼著字面跳脫字元、終端機控制碼、編譯器參數時漏掉；設定寫壞時 pre-commit 印出整份設定。

- `flutter test test/tool/pre_commit_hook_test.dart test/tool/secret_scan_gate_test.dart`：新增的測試改之前紅，改之後全過。「被中斷時刪暫存檔」那條另外拿掉 hook 的 `trap` 確認會紅。
- 用新規則掃整個工作樹（追蹤中加沒被忽略的檔，同完整閘門）：`no leaks found`。
