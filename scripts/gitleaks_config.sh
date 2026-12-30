#!/bin/sh
# 印出 gitleaks 的設定：repo 的 .gitleaks.toml，加上這台電腦的使用者名稱一條規則。
# 名稱在執行時才讀（`id -un`），不寫進 repo。pre-commit 與完整閘門的密鑰掃描都用它，
# 要在放著 .gitleaks.toml 的目錄跑這支。
user=$(id -un) && [ -n "$user" ] || {
  echo "gitleaks_config.sh: 讀不到使用者名稱（id -un）" >&2
  exit 1
}
escaped=$(printf '%s' "$user" | sed 's/[][\.*^$+?(){}|]/\\&/g')
# 寫成字面的跳脫字元（JSON log 的 `\n`）與終端機色碼（含清行、移游標的控制碼），結尾是英數字，但後面是新的字。
boundary='\\[ntrfvb]|(?:\x1b|\\(?:e|033|x1b|u001b))\[[0-9;]*[A-Za-z]'
# 前後不是英數字才算：`proxy` 這種剛好含有名稱的字不擋，`-名稱-`、`_名稱` 要擋。
# 接在 .gitleaks.toml 後面，不用 `[extend] path`：那樣原本指定 `targetRules` 的
# 排除不再生效。
cat .gitleaks.toml || exit 1
cat <<CONFIG

[[rules]]
id = "local-user-name"
description = "user name of this computer"
regex = '''(?i)(?:^|[^a-z0-9]|$boundary)($escaped)(?:[^a-z0-9]|\$)'''
secretGroup = 1
CONFIG
