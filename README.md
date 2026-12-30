# LiveTranslate

最近 token 大富裕，而且正好准备看红白，就顺手 AI slop 了一个实时演唱会翻译软件（日语 to 中文）。

原理也很简单，首先通过 Apple SoundAnalysis 判断当前是日常对话还是音乐环节。

日常对话基于 Apple SpeechTranscriber 进行实时语音识别（ASR），音乐环节因为红白自带日文歌词，所以直接基于 Apple Vision 进行画面文字识别（OCR）。最后统一通过 Apple Translation 进行日译中。

因为歌曲部分可以直接读字幕，效果比用 ASR 硬听歌词好得多。不过主持人的 talk 环节就一般了，尤其是涉及人名和多人对话的时候。

另一个好处是整套方案完全基于 macOS 原生框架，不需要自己部署 ASR 模型，也不需要调用云端 API。装好系统语言包就可以离线使用了。

不过仔细想想，talk 环节没有字幕，但是唱歌反而有字幕的节目，我平时看的好像也只有红白了，，，

**[下载 LiveTranslate 0.2.2（Apple 芯片版）](https://raw.githubusercontent.com/yjn3724/LiveTranslate/main/Releases/LiveTranslate-0.2.2-macOS-arm64.zip)** · [校验值](Releases/SHA256SUMS.txt) · [浏览源码](LiveTranslate/Sources)

## 关于部署与使用

1. 在 GitHub Releases 中下载压缩包，解压后打开 LiveTranslate.app。
2. 在「系统设置 → 通用 → 语言与地区 → 翻译语言」中下载日语和简体中文离线翻译包。
3. 打开软件，在「诊断」中确认日语语音识别和翻译资源是否就绪。
4. 点击「选择窗口并开始」，选择正在播放演唱会的浏览器或者播放器窗口。
5. 双击预览画面，框选日文歌词所在区域，就可以开始使用了。节奏比较快的歌曲可以开启「快歌」模式。

## 效果展示

### 控制台 · 自动模式

右侧的「声音检测」显示当前为演唱。左侧青色虚线框标出日文歌词的识别范围，双击预览就能放大调整。

<p align="center">
  <img src="LiveTranslate/docs/screenshots/console.png" width="620" alt="LiveTranslate 控制台处于自动模式，正在识别 Safari 窗口。左侧预览框选了日文歌词，右侧显示演唱状态和声音检测条。">
</p>

### 主持人串场 · 语音转写

主持人介绍下一组嘉宾时，LiveTranslate 从音轨识别日语，在画面下方同时显示日文原文和简体中文译文。

![嘉宾手持话筒站在舞台上，画面下方显示主持人介绍嘉宾时的日中双语悬浮字幕](LiveTranslate/docs/screenshots/speech.png)

### 现场演唱 · 歌词识别

画面中已有日文歌词时，框选歌词区域，LiveTranslate 就会跟随换行更新译文。图中白色大字是节目原有的歌词，黑色半透明框里是应用显示的双语字幕。

![舞台全景，节目原有的日文歌词下方叠加了 LiveTranslate 的日中双语字幕](LiveTranslate/docs/screenshots/lyrics.png)

## 下载与安装

点击上方的下载链接获取应用 ZIP 包。解压后将 `LiveTranslate.app` 放到「应用程序」文件夹中。此版本使用本地临时签名，尚未通过 Apple 公证，macOS 可能阻止打开。你也可以按下文说明从源码构建。

## 使用条件

- Apple 芯片，部署目标为 macOS 26.0 或更高版本。预览版在 macOS 27.3.1 上构建。
- 讲话模式依赖系统已安装的日语语音转写资源。请在应用的「诊断」里检查本机状态。缺少日语听写时仍可使用歌词模式。
- 翻译需要日语和简体中文离线资源。请在「系统设置 → 通用 → 语言与地区 → 翻译语言」中检查或下载。资源由系统管理，可能需要网络和额外磁盘空间。翻译资源未就绪时显示日文。
- 窗口模式需在 macOS 的共享选择器里授权目标窗口。声音来自该窗口所属的整个应用。请先静音同一浏览器内其他会发声的标签页。程序不录麦克风，不保存采集到的音视频或字幕，不调用云端识别服务。

## 使用

1. 打开应用，选「自动」或「歌词」，点「画面自检」测试日文图像和译文。自检不包含音轨，检查语音识别请选有日语讲话的本地视频。
2. 点击「选择窗口并开始」共享播放窗口。点击「本地视频」可按原速静音分析系统支持的视频文件。受保护内容可能无法捕获。
3. 自动模式在语音和画面之间切换。「讲话」只使用转写。「歌词」需要画面里已有日文歌词。双击预览可放大并框选日文行。框内拖动平移选区，拖边框调整大小，按住 Shift 拖动重画，方向键微调。按回车应用，Esc 取消。
4. 遇到快速换行的歌曲，在「自动」或「歌词」模式下打开「快歌」。画面采样上限会从每秒 4 帧提高到 8 帧，保留防抖规则，同时增加一些计算负载。
5. 点「停止」或按 ⌘. 结束采集，按 ⌘Q 退出。关闭控制台窗口只会收起界面。菜单栏图标可重新打开控制台。

## 从源码构建

安装带 macOS 26.4 或更新 SDK 的 Xcode 或 Command Line Tools，确保 xcrun 指向对应开发工具。此预览使用 Swift 6.4.4 和 macOS 27.3 SDK 构建。应用运行时不需要安装开发工具。

在仓库根目录执行以下命令。构建使用本机 SDK 和系统工具，无需下载第三方依赖。生成的应用位于 `LiveTranslate/LiveTranslate.app`。

```bash
cd LiveTranslate
bash build.sh
```

## 测试

在上一步进入的 `LiveTranslate` 子目录内执行以下命令。

```bash
bash scripts/test.sh
bash scripts/crop-test.sh --geometry-only
```

第一项检查字幕切换和防抖规则。第二项检查选区和坐标，去掉 `--geometry-only` 可加入 Vision 识别检查。用自备文件检查实际日中翻译时可执行 `bash scripts/video-test.sh "/path/to/video.mp4" 0 30 auto`。视频测试默认只打印事件、数量和耗时。
