---
status: accepted
decided-by: you
ticket: 012
---
# 遮蔽時留下簽名網址的有效期

2026-11-12。票 10 後：擁有者決定遮蔽函式留下簽名網址裡純時間戳的有效期參數（`deadline`、`expire`、`expires`、`expiry`，值是 10 或 13 位數；不是憑證），照 `w_rid` 的前例：`AGENTS.md`〈公開 repo〉擴充那一句，`app/test/core/redaction_test.dart` 有「不遮」與「仍要遮」的案例。bilibili 的 resolveStream fixture 已重錄，案例加 `expect: {expiresAt: true}`，契約測試驗得到有效期讀自 `deadline`。`expiresAt` 在約定裡仍是選填。
