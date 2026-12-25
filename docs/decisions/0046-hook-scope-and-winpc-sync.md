---
status: accepted
decided-by: together
feature: 開發閘門
---
# pre-commit 只在改到 app/ 時跑，winpc 以 SSH 同步

2026-11-06。M0 拆票：pre-commit 只在 commit 改到 `app/` 時跑 `--quick`，舊版緊急修正不受新版閘門影響；`winpc` 以 SSH 同步工作樹，不 push 分支。擁有者確認，已寫進 plan §4。
