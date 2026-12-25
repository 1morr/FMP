---
status: accepted
decided-by: together
ticket: 014
---
# 宿主網路留在 plugins/src/

2026-11-12。票 12：擁有者確認宿主網路留在 `plugins/src/`（票 08 的做法），plan §1.2 照實作改（`core/` 不放網路）；依音源限流要做時再定在哪一層（plan §1.4）。ADR 0038〈如何確認〉結尾改成指出三個閘門步驟。串流網址不比對 manifest 網域、header 照單全收的缺口延後到 M1（媒體網域）與 M2（擋憑證 header），寫進 plan §5.3、§5.4。
