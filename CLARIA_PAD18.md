# Claria Pad18

Claria Pad18 是 [AritxOnly/MeloX-Overtone](https://github.com/AritxOnly/MeloX-Overtone) 的公开衍生分支（fork），面向 iPadOS 18.7.2 提供接近 Apple Music 的播放器布局、歌词、评论、队列与播放控制体验。底层播放、曲库、歌词引擎与网络层复用 Overtone 主体代码，本项目主要重构 Pad18 播放器显示层。

- 当前版本：`1.7.2` / build `15`
- 最低系统：iPadOS / iOS `18.0`
- 架构：`arm64`
- 下载：见 [Releases](https://github.com/MakiseKurisu777/MeloX-Overtone/releases)（附件为**未签名 IPA**，安装前请自行签名）
- 许可证：[GPLv3](LICENSE)，上游版权归 MeloX / Overtone 原作者所有

## 本版（Build 15）内容

- 播放器专辑封面按 iPadOS 18.7.2 官方布局改为 413×413pt、top=77pt（1194×834pt 基准），并保留可点歌手/专辑副标题与官方紧凑双圆钮操作区。
- 修复评论切换到歌词时的抽搐、长时间发虚和透明度过低：Pad18 歌词面板改为纯透明度交叉淡入淡出，不再叠加 spring 缩放/位移动画与入场焦点 gate。
- 歌词 / 评论 / 队列页面切换统一为 `easeInOut 0.24s` 渐变；底栏激活态同步渐变。
- 恢复全屏 Skyline 歌词的模糊封面背景并隐藏底层播放器控件；全屏期间暂停底层歌词引擎刷新。
- 修复 App 切后台再回前台播放器封面消失：增加强引用封面缓存、失败重试与回到前台强制恢复。
- 修复音量条消失，统一系统音量桥与自定义滑块的拖动动画；系统音量变化通过 `AVAudioSession.outputVolume` 回写。
- 默认进入播放器即显示歌词；侧栏显示歌单入口；歌单首次打开与播放列表动画保持。
- 搜索栏、评论页/队列页顶部与底部避让、播放列表动画等既有修复保留。

更完整的 Build 15 变更、三轮自审与验证记录见 [docs/CLARIA_PAD18_RELEASE_NOTES.md](docs/CLARIA_PAD18_RELEASE_NOTES.md)。

## 构建

构建配置在仓库根目录 `Pad18.xcconfig`：

- `MARKETING_VERSION = 1.7.2`
- `CURRENT_PROJECT_VERSION = 15`
- `SWIFT_ACTIVE_COMPILATION_CONDITIONS = CLARIA_PAD18`
- `TARGETED_DEVICE_FAMILY = 2`
- `CODE_SIGNING_ALLOWED = NO`

推荐使用 Xcode 26.3 或更高版本打开 `MeloX.xcodeproj`，Release / iOS / arm64 构建。命令行参考：

```sh
/Applications/Xcode.app/Contents/Developer/usr/bin/xcodebuild build \
  -project MeloX.xcodeproj \
  -target MeloX \
  -configuration Release \
  -sdk iphoneos -arch arm64 \
  -xcconfig Pad18.xcconfig \
  SYMROOT=build/Products \
  OBJROOT=build/Intermediates \
  EXCLUDED_SOURCE_FILE_NAMES=Assets.xcassets \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO
```

说明：本机构建环境在编译 Asset Catalog 时存在 Metal Toolchain 限制，因此 Build 15 产物由 Release arm64 可执行文件与上游构建产出的 `Assets.car` / AppIcon 资源合并后打包为 IPA。在完整 Xcode 环境中可直接使用 Xcode 构建并打包。

签名安装时需为 App 与 `MeloXLyricsWidget` 配置自己的 Bundle ID / 签名；若启用歌词小组件，请同时启用 App Group（上游默认 `group.com.aritxonly.MeloX`）。

## 与上游的关系

- 上游项目：[youshen2/MeloX](https://github.com/youshen2/MeloX) → [AritxOnly/MeloX-Overtone](https://github.com/AritxOnly/MeloX-Overtone)
- 本仓库为 Overtone 的公开 fork，保留上游 GPLv3 许可、第三方组件许可与版权声明。
- 上游 `main` 与其他平台（macOS / Apple Watch）的新功能不保证与本分支同步；本分支聚焦 iPadOS 18 的 Pad18 播放器体验。
- 本项目不包含 Apple Music 的二进制、源代码或音乐媒体资源；界面与交互通过对公开 API 与可观察行为的设计还原实现。

## 免责声明 / Disclaimer

本项目为非官方开源衍生项目，仅供学习与研究使用：

- 与 Apple Inc.、Apple Music、网易云音乐（NetEase Cloud Music）及其关联公司不存在任何隶属、合作、赞助或授权关系。
- Apple Music、iPadOS 等名称与商标归 Apple Inc. 所有；网易云音乐相关名称与商标归其权利人所有。
- 项目不提供、不分发任何音乐音频、歌词内容或 Apple 专有资源，所有在线内容均来自用户自行配置的第三方服务，使用者应自行遵守所在地法律法规、服务条款与版权要求。
- 本项目按现状提供，不提供任何明示或暗示担保；因使用、签名、安装或分发产生的风险由使用者自行承担。
- 下载或获取本项目构建产物后请在 24 小时内删除；如不同意上述条款，请勿使用或分发。

This is an unofficial open-source fork for learning and research only. It is not affiliated with, sponsored by, or authorized by Apple Inc. or NetEase Cloud Music. Apple Music and iPadOS are trademarks of Apple Inc. No music content or Apple proprietary resources are included. Provided “as is” without warranty of any kind. Delete downloaded copies within 24 hours.

## 许可与致谢

- 主体代码遵循 [GNU GPLv3](LICENSE)，上游版权归 MeloX / Overtone 作者及贡献者所有。
- 第三方组件与模型保留各自许可证与 NOTICE：GRDB.swift、ZIPFoundation、NeteaseAPI、PVTool、BeatNet 等，详见仓库 `LICENSE`、`MeloX/Resources` 内 NOTICE/COMMERCIAL 文件与各 vendor 目录。
- 感谢 Overtone 上游作者与贡献者，以及所有第三方开源项目作者。
