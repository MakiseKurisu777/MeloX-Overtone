# Claria Pad18 v1.7.2 (Build 15) 更新日志

## 简体中文

- **专辑封面尺寸更正**：按 iPadOS 18.7.2 播放器布局修正为 413×413pt、top=77pt；恢复可点歌手/专辑副标题与官方两圆钮操作行。
- **修复评论 → 歌词抽搐/发虚**：Pad18 歌词页改走纯透明度交叉淡入淡出快速路径，移除透明度 spring/位移叠加与入场聚焦 gate，保留上游歌词引擎的无动画初始对齐。
- **统一切页动画**：歌词、评论、队列全部使用 `easeInOut 0.24s` 渐变；底栏图标激活态使用 0.16s 渐变；默认进入播放器显示歌词。
- **修复后台回前台封面消失**：封面缓存增加强引用保留，播放器列/背景视图监听 `didBecomeActive` 强制恢复与重试；SwiftUI 背景按前台 generation 重建。
- **修复音量条消失并统一拖动动画**：修正首帧音量模式初始化；系统音量桥不再使用 `alpha=0.01`；音量条与进度条共用同一 `Pad18ScrubberControl` 弹簧动画，系统音量变化通过 `AVAudioSession.outputVolume` 同步。
- **全屏歌词**：恢复模糊封面背景、隐藏底层播放器控件、进入/退出 0.2s 渐变；全屏期间暂停底层歌词页刷新以降低开销。
- **保留既有修复**：搜索栏显示与下拉避让、评论/队列面板顶部与底栏避让、侧栏歌单入口、歌单首次点击动画、评论/查看歌手/查看专辑等操作。

## English

- **Artwork geometry**: aligned to iPadOS 18.7.2 Now Playing metrics — 413×413pt artwork at top=77pt; restored tappable artist/album subtitle and compact two-button action row.
- **Fixed comments → lyrics stutter/fade**: Pad18 lyrics now use a pure opacity cross-fade fast path with no layered spring/offset presentation or focus-readiness gate, keeping the upstream lyrics engine’s non-animated initial alignment.
- **Unified page transitions**: lyrics, comments and queue all cross-fade with `easeInOut 0.24s`; bottom bar active state animates in 0.16s; player opens on lyrics by default.
- **Fixed missing artwork after returning from background**: pinned artwork cache, retry/force reload on `didBecomeActive`, and generation-keyed SwiftUI backgrounds.
- **Fixed missing volume bar and unified drag animation**: corrected initial volume-mode state; removed `alpha=0.01` workaround for the system bridge; volume and seek share the same `Pad18ScrubberControl` spring animation with `AVAudioSession.outputVolume` sync.
- **Full-screen lyrics**: restored blurred artwork backdrop, hid underlying player controls, 0.2s ease transitions, and paused the background lyrics engine while full screen.
- **Preserved fixes**: search bar placement/scrolling, comments/queue panel insets, sidebar playlists, first-open playlist animation, and song action menu entries.

## 安装说明

- 附件：`Claria-Pad18-1.7.2-build15-unsigned.ipa`（未签名，arm64，最低 iPadOS 18.0）
- 安装前请自行签名；主 App Bundle ID 为 `com.aritxonly.MeloX`，歌词小组件为 `com.aritxonly.MeloX.LyricsWidget`。
- Build 15 本轮仅提供真机未签名 IPA，不包含模拟器构建。

## 验证与限制

- 构建：Xcode Release / iphoneos / arm64，`BUILD SUCCEEDED`；主 App 与 Widget 版本均为 `1.7.2 (15)`。
- IPA：`unzip -tq` 通过；45 个文件、0 符号链接；`_CodeSignature` / `embedded.mobileprovision` 不存在；架构 arm64；资源文件与上游构建一致。
- 本机无模拟器且未连接真机，已完成三轮源码静态审查、Release 编译和 IPA 结构校验；真机手势、后台恢复与系统音量桥行为需安装后确认。

## 免责声明

本项目为非官方开源衍生项目，与 Apple Inc.、Apple Music、网易云音乐及其关联公司无任何隶属、合作或授权关系。仅供学习研究使用，不包含任何音乐内容或 Apple 专有资源；下载后请于 24 小时内删除。使用本项目产生的一切风险由使用者自行承担。

This is an unofficial fork for learning and research only, not affiliated with Apple Inc. or NetEase Cloud Music. Provided “as is” without warranty. Delete downloaded copies within 24 hours.
