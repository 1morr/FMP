// 這首為什麼不能播：YouTube 只給狀態與一句英文（票 079），沒有原因的代碼。

export interface PlayerResponse {
  playabilityStatus?: {
    status?: unknown;
    reason?: unknown;
    errorScreen?: {
      playerCaptchaViewModel?: unknown;
      playerErrorMessageRenderer?: { subreason?: Text };
    };
  };
  videoDetails?: { isLive?: unknown; isLiveContent?: unknown; isUpcoming?: unknown };
  streamingData?: { adaptiveFormats?: unknown; expiresInSeconds?: unknown };
}

/** InnerTube 的一段文字：整句，或拆成好幾段。 */
export interface Text {
  simpleText?: unknown;
  runs?: { text?: unknown }[];
}

export function textOf(text: Text | undefined): string | undefined {
  if (typeof text?.simpleText === 'string') return text.simpleText;
  if (!Array.isArray(text?.runs)) return undefined;
  return text.runs.map((r) => (typeof r?.text === 'string' ? r.text : '')).join('');
}

/**
 * 說得出原因的字眼，依序比對：只看關鍵字，YouTube 改了句子也多半認得；請求固定
 * 用英文（`hl: 'en'`）。擋掉與要求驗證的排最前面：那不是這首歌的問題。
 */
const REASONS: [RegExp, PluginErrorCode][] = [
  [/\bbot\b|captcha|unusual traffic/, 'source_blocked'],
  // 整個 session 被限流（yt-dlp `_video.py`），換一首也一樣。單獨的「稍後再試」不算。
  [/\bcontent\b.*\bavailable\b.*try again later/, 'source_blocked'],
  [/\bprivate\b/, 'unavailable_private'],
  [/\bcopyright\b/, 'unavailable_copyright'],
  [/\b(country|countries|region|location)\b/, 'unavailable_region'],
  [/\bmembers?(hip)?\b/, 'unavailable_membership_required'],
  [/\bage\b|age-restricted|inappropriate/, 'login_required'],
  [/\blive\b|\bpremieres?\b/, 'unavailable_live'],
  [/\b(removed|deleted|terminated|closed)\b/, 'not_found'],
];

/** 播不了時丟對應的錯誤；可以播就什麼都不做。 */
export function checkPlayable(player: PlayerResponse): void {
  const { status, reason, errorScreen } = player.playabilityStatus ?? {};
  if (typeof status !== 'string') {
    throw new PluginError('parse_failure', 'player without a playability status');
  }
  const { isLive, isLiveContent, isUpcoming } = player.videoDetails ?? {};
  const live = isLive === true || isUpcoming === true;
  if (status === 'OK' && !live) return;
  const said = [
    typeof reason === 'string' ? reason : '',
    textOf(errorScreen?.playerErrorMessageRenderer?.subreason) ?? '',
  ].join(' ');
  const code = (): PluginErrorCode => {
    if (errorScreen?.playerCaptchaViewModel !== undefined) return 'source_blocked';
    const known = REASONS.find(([words]) => words.test(said.toLowerCase()));
    if (known !== undefined) return known[1];
    if (live || isLiveContent === true || status === 'LIVE_STREAM_OFFLINE') {
      return 'unavailable_live';
    }
    if (status.startsWith('AGE_')) return 'login_required';
    // LOGIN_REQUIRED 也走這裡：沒說是年齡、私人還是要驗證，不猜。
    return 'unavailable';
  };
  throw new PluginError(code(), `${status}: ${said.trim()}`);
}
