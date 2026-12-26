---
status: accepted
decided-by: together
feature: 開發閘門
---
# 舊版的 CI 只由人手動啟動，取代決定 0093

擁有者 2026-12-27 說舊版的檢查「可以略過吧完全」，同意改成手動。

- `ci.yml` 拿掉 push 與 pull request 的觸發，只留 `workflow_dispatch`。
- 平常做新版不跑舊版的分析與測試。真的要改舊版時手動跑一次，那一次要綠。
- 根目錄的 `analysis_options.yaml` 排除 `docs/`：證據裡的新版程式片段在舊版解析不到。

為什麼：舊版凍結了，時間要花在新版。2026-12-27 的一次推送讓它紅，原因是新版的證據檔，不是舊版壞掉。

代價：舊版被弄壞不會自動知道，外部送來的 pull request 也不會自動檢查。
