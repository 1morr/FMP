---
status: accepted
decided-by: you
feature: 插件
---
# 不做插件市集，插件都放在本 repo

擁有者 2026-12-27 定：「不做插件市集了，直接在當前repo中吧」。取代[決定 0131](0131-plugin-market-own-use-first.md)，回到 [ADR 0038](0038-js-plugins-bundled-with-app.md) 的做法。

- 插件的原始碼都在 `app/plugins/`，隨 App 打包；宿主 API 和插件在同一個 commit 一起改。
- 不做：從索引安裝別人的插件、讓使用者貼插件來源網址、另開一個放社群插件的 repo。
- 照舊：App 內可以單獨更新這些內建插件，不必重裝 App（ADR 0038，brief §5.1）。
- 要加新音源，就在本 repo 加一個插件目錄，過契約測試與審查才合併。

換來什麼：不必做安裝、來源管理與審核別人的程式，也不必為了外部插件凍結介面。

代價：別人不能自己裝音源，要等它進本 repo。
