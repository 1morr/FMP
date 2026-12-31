---
status: accepted
decided-by: you
feature: 外觀
---
# Windows 的中文用微軟雅黑

Windows 上三種介面語言都指定同一組字型：Segoe UI Variable Text → Segoe UI（Windows 10）→ Microsoft YaHei UI → Malgun Gothic（韓文）。其他平台照舊用系統字型。擁有者 2026-12-31 同意建議。

不指定時系統照介面語言自己挑，繁體挑到正黑體：它的粗體在小字時把橫畫多的字壓細，同一個按鈕裡「重」細「試」粗（ISSUES 83），每個畫面都看得到。雅黑沒有這個問題，常用的繁簡中文與日文字一個不缺，一首歌名不會用到兩個字型。量到的數字在 `docs/evidence/issue-83-84/README.md`。

代價：雅黑是大陸字形，句號、逗號在左下角。

放棄的做法：正黑體（台灣字形，但粗細不一）；把字型包進 App（台灣字形又粗細一致，但 App 會變大）。之後想改成包進 App，只動 `app/lib/platform/ui_font.dart` 與字型檔。
