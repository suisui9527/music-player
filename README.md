# Music Player · 自制音乐播放器（第二版）

Folia 风格动态歌词播放器，音源靠导入 JS 文件。
壳子不内置在线音源（只有一个 iTunes 试听的示例音源验证链路）。

## 功能

- 导入 JS 音源：文件 / 链接，导入前预览域名，沙箱隔离运行
- 支持 LX Music 自定义音源 JS（如星海音乐源）：自动识别格式，
  搜索走播放器内置的网易云 / 酷我接口，播放链接和歌词交给 LX JS 取。
  QQ / 酷狗 / 咪咕 / 汽水搜索还没接（QQ 要登录，其余接口未验证），
  LX JS 声明了这些平台也不会出假结果
- 多音源聚合搜索，队列播放，随机/单曲循环，音质参数传给音源
- C 炫彩大字动态歌词（主主题），A 原味 / B 极简可切换
- 后台播放、锁屏控制、控制中心、AirPlay（原生 AVPlayer）
- 收藏、播放历史，本地保存

## 怎么出 IPA（GitHub Actions 云端编译）

1. 在 GitHub 建一个仓库（私有也行），把本目录所有文件推上去
   （注意 `.github/workflows/build-ipa.yml` 不能漏，网页上传时隐藏文件夹容易漏，
   建议用 GitHub Desktop 或 git 命令行推）
2. 仓库页打开 Actions，点 `Build unsigned IPA` → Run workflow
   （推到 main 分支也会自动跑）
3. 跑完在 Artifacts 下载 `FoliaPlayer-unsigned-ipa`，里面是未签名 IPA
4. 用 Sideloadly + 自己的 Apple ID 自签装到 iPhone（免费账号 7 天续签）

## 写自己的音源 JS

看 `音源JS模板.js`，四个方法：search / playUrl / lyric。
宿主提供 host.http、host.crypto、host.storage、host.log。
只能访问导入时确认过的域名。

## 已知限制（第二版）

- LX 音源只有网易云 / 酷我能搜能播；QQ / 酷狗 / 咪咕 / 汽水待接搜索
- 歌词只支持 LRC 逐行（逐字歌词以后）
- 配色按歌曲生成，还没做封面取色
- 没有缓存下载、均衡器、歌单导入
