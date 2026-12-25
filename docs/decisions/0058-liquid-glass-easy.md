---
status: accepted
decided-by: you
ticket: 007
---
# 玻璃元件用 liquid_glass_easy

2026-11-12。M0 票 05b：擁有者看過四平台對照圖後選定玻璃元件用 `liquid_glass_easy`，之後親手試過 macOS、Windows 的互動 prototype 後確認（我推薦自己用 `BackdropFilter` + shader 做，留作退路寫進 plan §7）；捲動中不降級、元件要能執行期切級；iOS、macOS、Windows 跟系統「降低透明度」退到 minimal，Android 不提供。推翻原本的「Windows 最高到 standard」與「捲動時降到 standard」（事實 K10 舊說法、`DESIGN.md` §1.4），brief §11、§17、plan §1.4、§7、〈待決〉P5 與 `DESIGN.md` 在票 05b 的分支修改（ded7555f、a7237f80）。
