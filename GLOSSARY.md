# FMP

FMP 是跨平台的音樂播放器：App 本體只負責播放、音樂庫與介面，音源由插件提供。

## 宿主與插件

**宿主（Host）**：
FMP App 本體，負責播放、音樂庫、介面與平台整合，不含任何音源專屬的邏輯。
_Avoid_：核心、主程式

**插件（Plugin）**：
隨 App 打包、可單獨更新的模組，實作一個音源或一個歌詞源。
_Avoid_：擴充、腳本、provider

**音源（Source）**：
提供曲目與串流的第三方平台，例如 Bilibili、YouTube、網易雲音樂。
_Avoid_：來源、平台

**歌詞源（Lyrics source）**：
只提供歌詞、不提供可播放曲目的第三方服務，例如 lrclib。

**插件能力（Plugin capability）**：
插件宣告自己做得到的一件事，例如搜尋、解析串流、讀取或寫入遠端歌單；宿主依此決定介面出現哪些入口。
_Avoid_：功能、feature

**平台能力（Platform capability）**：
App 在某個作業系統上做得到的一件事，例如背景播放、系統媒體控制、登入 WebView。

## 曲目與播放

**曲目（Track）**：
音源上的一首可播放音訊，由音源和它在音源內的識別碼確定。
_Avoid_：歌曲、song、media

**作者（Author）**：
曲目在音源上掛名的人或頻道：B 站的 UP 主、YouTube 的頻道、網易雲的歌手。
_Avoid_：歌手、UP 主、artist、uploader

**分 P（Part）**：
B 站一支影片裡的其中一段音訊；每個分 P 是一首獨立的曲目。

**存取等級（Access level）**：
一首曲目在目前帳號下能怎麼聽：免費、需會員、需付費、只有試聽。
_Avoid_：VIP 標記、fee

**試聽（Trial）**：
音源只給一段片段、不給整首的情況。

**串流（Stream）**：
插件為一首曲目解析出的音訊網址，可以直接播放，會過期。

**排行榜（Chart）**：
音源上依熱度排出的一張曲目榜，取前幾名；首頁的「近期熱門」每個音源一張，不需登入。
_Avoid_：熱門榜、top list

**曲目資訊（Track info）**：
插件給的一首曲目的詳細資料，例如專輯、發佈日期、播放數、簡介；給不了的欄位不顯示。
_Avoid_：詳情、metadata

**音訊後端（Audio backend）**：
宿主裡實際把串流播出聲音的元件；Android、iOS、macOS 用 just_audio，Windows 用 media_kit，播放核心只透過同一個介面使用它。
_Avoid_：播放器、player、engine

**佇列（Queue）**：
要播放的曲目序列，含播過的與接下來的；畫面永遠照播放順序排。
_Avoid_：播放清單

**隨機（Shuffle）**：
打亂佇列的播放順序；開著時正在播的那首在最上方，其餘打亂排在後面，關掉時恢復原順序。
_Avoid_：亂序、隨機播放

**循環（Repeat）**：
佇列播到最後一首之後怎麼辦，三種：不循環（停）、列表循環（回第一首，隨機時重新打亂）、單曲循環（自然播完重播同一首）。
_Avoid_：重複、loop

**原順序（Original order）**：
隨機開著時留著的、打亂前的佇列順序；佇列畫面照的是播放順序，不是它。

**臨時播放（Temporary play）**：
在佇列之外播放一首曲目（B 站多 P 可以整組）；播完或按上一首、下一首時，回到佇列原本那首，並依設定倒退幾秒接著播，或從頭播。
_Avoid_：插播、試播

## 音樂庫

**歌單（Playlist）**：
本地歌單與匯入歌單的統稱。

**本地歌單（Local playlist）**：
只存在 App 裡、使用者可以任意編輯的歌單。

**遠端歌單（Remote playlist）**：
存在音源上的歌單，例如 B 站收藏夾、YouTube 播放清單、網易雲歌單。
_Avoid_：收藏夾、線上歌單

**匯入歌單（Imported playlist）**：
某個遠端歌單在 App 裡的唯讀鏡像，定期刷新，以遠端為準。
_Avoid_：同步歌單、訂閱

**刷新（Refresh）**：
讓匯入歌單的內容和它的遠端歌單一致。
_Avoid_：同步

**遠端寫入（Remote write）**：
改動遠端歌單的動作：建立歌單、加入曲目、移除曲目。

## 帳號

**帳號（Account）**：
使用者在某個音源的登入身分；每個音源最多一個。

**會員狀態（Membership）**：
帳號在音源上的付費會員等級與到期日。
_Avoid_：VIP

## 版本

**舊版（Legacy app）**：
repo 根目錄的現行 App，凍結中，只收緊急修正。

**新版（New app）**：
這次從零重寫、將取代舊版的 App。

## 現場與直播

**歌回（Singing stream）**：
主播以唱歌為主的直播，錄影常是一支兩三小時的長影片，裡面有十幾到幾十首歌。

**拆歌（Song segmentation）**：
把一支長影片切成一首首有起訖時間的歌，每首可以單獨播放與排進佇列。

**版本（Version）**：
同一首歌的不同錄音或演出，例如原版、現場、翻唱。

## 技術

**fjs**：
在 App 裡跑插件的 JS 引擎，底層是 QuickJS-NG。

**本機轉送（Local relay）**：
App 裡只有這台機器連得到的小伺服器，播放器向它要聲音；真的網址過期或斷線時由它補上，播放器不知道。
_Avoid_：代理、proxy

**HLS（HTTP Live Streaming）**：
把一段音訊描述成許多小段的播放清單；Apple 平台播 B 站的音訊靠它避免播到一半中斷。

**drift**：
Dart 的 SQLite 函式庫，佇列、設定與搜尋紀錄存在這裡。

**SMTC（System Media Transport Controls）**：
Windows 的系統媒體浮層與媒體鍵。
