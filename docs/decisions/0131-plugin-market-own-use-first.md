---
status: superseded
superseded-by: 0147
decided-by: together
feature: 插件
---
# 插件市集先只給自己用，官方插件留在本 repo

擁有者 2026-12-26 同意（「2-5照你建議」）。推翻 [ADR 0038](0038-js-plugins-bundled-with-app.md) 的兩點：不支援第三方來源、宿主 API 在 `app-v2.0.0` 凍結。

- 現在：從索引安裝插件只給擁有者自己用，不公開。
- 宿主 API 穩定之後才開放：官方索引只收合法公開的音源與自架服務，其他由使用者自己貼來源網址。B 站、YouTube 這類插件放進公開市集，被要求下架的對象會是這個 repo。
- 「穩定」指三個性質不同的音源都不用改宿主就能更新；在那之前宿主 API 隨時會變。
- 官方插件留在本 repo，宿主 API 和插件在同一個 commit 一起改；`fmp-plugins` 只放社群插件與作者指引。

2026-12-26 的實驗：看不到宿主原始碼的 agent 做出 Internet Archive 與 Navidrome 兩個插件，都在 macOS 的 App 裡播放；使用者自填伺服器要替宿主加設定欄位。封面與串流網址目前不比對網域，開放前要補。
