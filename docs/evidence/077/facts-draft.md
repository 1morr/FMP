# 事實草稿：B 站的媒體主機

給大腦併進 `docs/research/facts-sources.md`〈Bilibili〉的草稿，編號由合併時給。

- **F?** B 站 playurl 的 `baseUrl`、`backupUrl` 會落在好幾家的主機。同一條音訊軌的主網址常派給 P2P 節點（PCDN），備用的才是一般鏡像；P2P 節點用非 443 的連接埠，`upos-*302*` 這種主機用 302 轉到別的網域。插件宣告的 `mediaDomains` 與來源：

  | 宣告 | 是什麼 | 來源 | 我們實際連過 |
  | --- | --- | --- | --- |
  | `*.bilivideo.com` | 一般鏡像 `upos-*`、自建節點 `cn-*`、`*-gotcha*` | fixture `resolveStream/first-part.json`、事實 F22、F30、`docs/evidence/044/cdn-range.txt`；外部清單 [1] | 有 |
  | `upos-hz-mirrorakam.akamaized.net` | Akamai（海外） | 同一份 fixture、事實 F21、F22、F30、044；[1] | 有 |
  | `upos-bstar1-mirrorakam.akamaized.net` | Akamai（東南亞） | [1] | 沒有 |
  | `*.mcdn.bilivideo.cn` | PCDN，看過埠 8082 | 舊的重寫版（tag `archive/trellis-rewrite-20261106`）的 `redaction_lists.dart` 與 bilibili 插件筆記；[2] | 沒有 |
  | `*.edge.mountaintoys.cn` | PCDN，看過埠 4483 | [2]、[3] | 沒有 |
  | `*.nexusedgeio.com` | `upos-sz-302ppio.bilivideo.com` 轉過去的 PCDN，看過埠 35672 | [4]，只有這一個公開實例（完整的 https 網址）；沒有資料說整個網域只給 B 站用 | 沒有 |

  兩個 PCDN 網域只宣告看過實例的那一層，不含同網域的其他子網域。沒列進去、看過有人提的：`*.szbdyd.com`（說已少見）、`*.ahdohpiechei.com`（只在分類清單裡，沒有完整網址）、`*.bilivideo.net`（[2] 的維護者說沒看過）、`*.smtcdns.net`（只有一篇部落格）、直接寫 IP 的（[5] 說是 App 端沒要 https 時才給）。`akamaized.net` 是大家共用的 CDN，只列得到的那兩台。

  舊版 App（`lib/`）沒有媒體主機的清單，不限制網域。漏列時：有別的網址就用別的，都沒有那首就跳過；log 有 `dropped a media URL on <主機>` 或 `Blocked <主機>`。可信度：前兩列實測，其餘是外部來源（2026-12-30 查）。

  1. <https://github.com/WhiteSevs/TamperMonkeyScript>，`BilibiliCDNServerList.ts`
  2. <https://github.com/SukkaW/Make-Bilibili-Great-Than-Ever-Before/issues/26>
  3. <https://github.com/z-mio/ParseHub/pull/212>
  4. <https://linux.do/t/topic/642419?page=3>
  5. <https://github.com/the1812/Bilibili-Evolved/issues/3234>
