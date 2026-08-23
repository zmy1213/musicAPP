# QuietMusic

QuietMusic 是一款面向 iPhone 和 iPad 的本地音乐与 MV 播放器。它把曲库、歌词、歌单、Bilibili 视频下载和本地 AI 歌词识别放在一个不依赖账号的 iOS 应用中，适合管理个人拥有的音乐与视频文件。

当前版本：**2.1.0**  
最低系统：**iOS / iPadOS 17.0**  
开发语言：**Swift 5 + SwiftUI**

## 功能概览

### 本地曲库

- 从“文件”App 批量导入 MP3、M4A、AAC、WAV、ALAC、FLAC 等音频，以及 MP4、MOV、M4V 等视频。
- 读取媒体内嵌的标题、歌手、专辑和封面；也支持导入同名封面图片。
- 单击歌曲即可播放，支持队列、下一首播放、顺序播放、列表循环、单曲循环和随机播放。
- 支持搜索、排序、收藏、播放次数统计、最近播放、歌单和重复媒体管理。
- 支持编辑标题、歌手、专辑，批量删除、批量加入歌单和导出/恢复曲库索引备份。
- 支持授权一个外部文件夹，在启动、回到前台或手动刷新时扫描新增媒体。

### 歌词

- 导入标准 LRC 歌词，播放时按时间轴高亮和滚动。
- 内置歌词编辑器，可整体提前或延后时间轴，最小调整单位为 0.1 秒。
- 支持完整 FireRedASR2 AED INT8 模型的本地 AI 歌词生成。
- AI 识别使用约 10 秒的无重叠片段，并将已完成片段写入本地缓存；任务中断后可以恢复，不必从头开始。
- AI 生成由应用级任务协调器持有，退出歌曲操作页面后仍会继续运行，完成或失败状态会保留。
- 模型只需下载一次，首次安装完成后会自动开始识别。

### MV 播放

- MV 独立曲库、搜索和播放进度记录，支持导入 SRT / VTT 字幕。
- 默认沉浸式横屏播放，支持等比铺满或显示完整画面。
- 播放画面长按可临时以 2 倍速播放，松开恢复正常速度。
- 可从 MV 提取音频：优先无重编码封装为 M4A，格式不兼容时才回退到高质量 AAC。
- iOS 26 及受支持硬件可按需开启 Video Toolbox 低延迟 AI 实时超分；不满足条件时会回退到普通播放或较轻量的 GPU 清晰化。
- AI 画质增强和补帧只在用户主动开启时运行；低电量或高温时会自动关闭高负载处理。

### Bilibili 与下载

- 通过 Bilibili 官方网页完成登录，App 不接触密码，登录会话只保存在本机。
- 支持搜索视频、粘贴收藏夹地址、预览视频和选择接口实际提供的画质。
- 支持单个或批量加入下载任务，下载队列显示进度、速度、预计剩余时间和失败原因。
- 使用系统后台下载会话，支持暂停、继续、重试、取消和应用重启后恢复。
- DASH 视频轨和 AAC 音轨在本机合并，不进行不必要的重编码。

### 播放体验与设备

- 支持后台音频播放、锁屏控制、控制中心、耳机按键和 AirPlay。
- 支持音量控制、睡眠定时、上一首/下一首和可拖动播放队列。
- 支持浅色、深色和跟随系统主题。
- 针对 iPad、分屏和 Stage Manager 使用自适应侧栏与紧凑布局。
- 音频播放使用 AVPlayer 系统硬件路径；暂停时释放音频会话，AI 识别使用受控线程数，文件夹扫描采用低频前台轮询，以减少不必要的耗电。

## 技术架构

```text
SwiftUI 界面
    |
    +-- MusicLibrary        曲库、歌单、歌词与媒体文件索引
    +-- PlayerController    AVPlayer、队列、锁屏控制与播放状态
    +-- DownloadManager      可恢复的视频下载队列
    +-- VideoGrabber         视频解析、画质候选与音视频合并
    +-- LocalLyricsGenerator FireRedASR2 AED INT8 + sherpa-onnx
    +-- MVLibraryView        MV 播放、字幕、超分和播放手势
```

曲库索引和歌单以 JSON 保存在 App 沙盒的 Documents 目录；媒体、封面、歌词、字幕和模型分别存放在独立目录。默认情况下不会上传本地媒体。

## 本地构建

环境要求：

- macOS
- Xcode 26 或更新版本
- iOS / iPadOS 17 SDK
- 一台已加入开发团队的 iPhone 或 iPad（用于真机播放、AI 和 Video Toolbox 测试）

1. 用 Xcode 打开 `QuietMusic.xcodeproj`。
2. 选择 `QuietMusic` Target，在 **Signing & Capabilities** 中设置自己的 Team。
3. 如 Bundle Identifier 冲突，将 `com.personal.QuietMusic` 改成自己的标识符。
4. 选择 iPhone 或 iPad 设备后运行。

也可以在终端构建：

```bash
xcodebuild \
  -project QuietMusic.xcodeproj \
  -scheme QuietMusic \
  -configuration Debug \
  -sdk iphoneos \
  -destination 'generic/platform=iOS' \
  -derivedDataPath /tmp/QuietMusic-build \
  build
```

构建所需的 iOS 二进制依赖位于 `QuietMusic/ThirdParty/`：

- `sherpa-onnx.xcframework`
- `onnxruntime.xcframework`

这些框架体积较大，发布仓库时建议使用 Git LFS、Release 附件或单独的依赖下载脚本。AI 歌词模型不会随 App 打包，首次使用时下载到 App 沙盒，约 1.2 GB。

## AI 歌词模型

应用使用 sherpa-onnx 的 FireRedASR2 AED INT8 模型进行本地识别：

```text
本地音频
  -> AVAssetReader 转换为 16 kHz 单声道 PCM
  -> 约 10 秒无重叠分段
  -> FireRedASR2 AED INT8
  -> LRC 时间轴
  -> 保存到本地曲库
```

AI 识别属于高负载任务，建议在电量充足、设备温度正常时运行。iOS 进入系统后台后，系统可能暂停 CPU 密集型任务；应用会保留分段缓存，回到前台后可以继续。

## 隐私与版权

QuietMusic 是本地优先应用。除 Bilibili 登录、视频搜索、视频解析和用户主动添加的下载任务外，不需要网络服务；媒体文件和 AI 识别结果不会自动上传。

本项目不包含破解 DRM、绕过会员验证或突破平台访问限制的功能。请只导入、下载和保存你拥有或依法有权使用的媒体内容，并遵守 Bilibili 及相关内容提供方的服务条款。

## 素材与许可

默认封面素材来源和许可信息见 [`CREDITS.md`](CREDITS.md)。第三方框架和模型分别遵循其上游项目的许可证，详见对应发布页和 `CREDITS.md`。
