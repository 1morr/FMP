---
status: accepted
decided-by: together
feature: 流程
---
# 改用一票一檔、獨立審查的流程

2026-12-25。票從 `.scratch/` 搬到 `docs/tickets/`，決定一個一檔，現況集中在 `docs/STATUS.md`，做事的方法在 `docs/WORKFLOW.md`。每張票由另一個沒參與實作的 session 審過才合併。

換它的原因：進度散在好幾處，擁有者看不到全貌；舊流程的審查由做票的 session 自己跑；每張票都跑四平台完整閘門、開工前要讀很多文件，做得慢。

票裡寫的 427 條小決定留在各票的〈舊流程的紀錄〉，沒有拆成檔。放棄的：舊的三支文件腳本（`check_docs.py`、`next_step.py`、`ticket_notes.py`），換成 `scripts/docs_check.py`；字元上限、程式碼不引章節號這幾條檢查沒有接過來。
