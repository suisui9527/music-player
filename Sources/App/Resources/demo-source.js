// 示例音源：iTunes 搜索 + 30 秒试听。用来验证播放器链路，
// 真正听歌请导入你自己的音源 JS。
globalThis.source = {
  name: '示例音源',
  version: '1.0.0',

  async search(keyword, page) {
    // 用美区商店：中国区不返回试听地址，中文关键词在美区也能搜
    const url = 'https://itunes.apple.com/search?term=' +
      encodeURIComponent(keyword) + '&media=music&limit=30&country=US';
    const res = await host.http.get(url);
    const list = (res.json && res.json.results) || [];
    return list
      .filter(s => s.previewUrl)
      .map(s => ({
        id: String(s.trackId),
        title: s.trackName,
        artist: s.artistName,
        album: s.collectionName,
        duration: Math.round((s.trackTimeMillis || 30000) / 1000),
        cover: (s.artworkUrl100 || '').replace('100x100', '600x600'),
        preview: s.previewUrl,
      }));
  },

  async playUrl(song, quality) {
    return song.preview;
  },

  async lyric(song) {
    return null;
  },
};
