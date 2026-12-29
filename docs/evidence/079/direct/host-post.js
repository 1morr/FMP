// 077 做完前宿主只有 GET：直接經 fjs 的 bridge 送 POST，由測試裡的假宿主接（engine/engine_test.dart）。
export const request = (req) => globalThis.fjs.bridge_call({
  op: 'http.request', url: req.url, method: req.method ?? 'GET', headers: req.headers ?? {}, body: req.body ?? '',
}).then((r) => { if (r?.error) throw new globalThis.PluginError(r.error.code, r.error.message); return r; });
