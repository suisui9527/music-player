// ===== Music Player播放器 · 音源 JS 模板 =====
// 把下面四个方法换成你自己的接口，存成 .js 导入播放器就能用。
//
// 宿主提供：
//   host.http.get(url, {headers}) / host.http.post(url, {headers, body})
//     -> Promise<{status, text, json}>
//   host.crypto.md5(s) / sha256(s) / base64Encode(s) / base64Decode(s)
//   host.storage.get(key) / set(key, value)   // 本音源专属存储
//   host.log(msg)
//
// 注意：只能访问导入时确认过的域名。接口域名写死在代码里，
// 导入时播放器会列出来让你确认。

globalThis.source = {
  name: '我的音源',
  version: '1.0.0',

  // 搜索：返回歌曲数组。id/title 必填，其余尽量给。
  // 多余字段会原样保存，playUrl 时传回来，可以放接口需要的私有字段。
  async search(keyword, page) {
    const res = await host.http.get(
      'https://example.com/api/search?q=' + encodeURIComponent(keyword) +
      '&page=' + page);
    const list = (res.json && res.json.list) || [];
    return list.map(s => ({
      id: String(s.id),
      title: s.name,
      artist: s.singer,
      album: s.album,
      duration: s.duration,   // 秒
      cover: s.pic,           // 封面图 URL
    }));
  },

  // 播放地址：quality 是 '128k' | '320k' | 'flac'
  // 返回 URL 字符串，或 { url, headers }（需要带请求头的流）
  async playUrl(song, quality) {
    const res = await host.http.get(
      'https://example.com/api/url?id=' + song.id + '&q=' + quality);
    return res.json.url;
  },

  // 歌词：返回 LRC 文本，没有歌词返回 null
  async lyric(song) {
    const res = await host.http.get(
      'https://example.com/api/lyric?id=' + song.id);
    return (res.json && res.json.lrc) || null;
  },
};
