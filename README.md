<p align="center"><img src="docs/logo.png" width="128" alt="Banana Intelligence"></p>
<h1 align="center">Banana Intelligence</h1>
<p align="center">原生、轻量的 macOS 翻译工具：划词、截图与网页全文双语对照。<br>本地 MLX 模型离线翻译，长文本可自动切换到任意 OpenAI 兼容 API。</p>

## 功能

| 场景 | 触发 | 呈现 |
|---|---|---|
| 划词翻译 | 全局快捷键（默认 `⌥D`） | 选区旁的 Liquid Glass 浮窗，流式出译文 |
| 截图翻译 | 全局快捷键（默认 `⌥S`）→ 框选 | 本地 OCR 后在同一浮窗出译文；复制按钮左边的按钮可切换查看 / 选择识别出的原文；设置页或菜单栏菜单里可设「截图后自动复制」原文或译文 |
| 网页全文 | 页面右侧的香蕉悬浮按钮 / 工具栏按钮 / 右键菜单 | 译文插在每段原文下方，再点一次恢复 |

- **本地引擎**：[`mlx-community/Hy-MT2-1.8B-4bit`](https://huggingface.co/mlx-community/Hy-MT2-1.8B-4bit)（约 1 GB），首次使用时在设置页下载，可选 Hugging Face 或国内镜像 `hf-mirror.com`。已用其他工具下载到 `~/.cache/huggingface/hub` 的会直接复用。
- **云端 API**：填入 OpenAI 兼容的 Base URL / API Key / Model 后，划词和截图里超过设定字数的文本自动走云端；**网页全文翻译只走云端 API**，必须先填好。API Key 只保存在系统钥匙串。
- **不采集任何数据**：没有遥测、没有账号、没有自动更新。浏览器扩展不持有 API Key，也不直接发翻译请求。

## 系统要求

- macOS 27 或更高
- Apple Silicon（M 系列芯片），建议 16 GB 内存

## 安装

1. 在 [Releases](../../releases) 下载 `BananaIntelligence-<版本>.dmg`，打开后把 **Banana** 拖进「应用程序」。
2. 启动后菜单栏会出现香蕉图标，点它 →「设置…」。
3. 在「本地模型」里点「下载模型」（或者先在「云端 API」里填好接口，立即可用）。
4. 首次划词时按提示在 系统设置 → 隐私与安全性 → 辅助功能 里允许 Banana；首次截图时允许「录屏与系统录音」。

### 浏览器扩展

- **Safari**：扩展随 App 安装。在 Safari 设置 → 扩展 里勾选 Banana Intelligence 并允许访问网站。
- **Chrome**：设置 → 浏览器扩展 →「安装到 Chrome…」，按界面上的三步操作（开启开发者模式 → 加载已解压的扩展程序 → 粘贴已复制好的路径）。也可以在 Releases 下载 `BananaIntelligence-chrome-<版本>.zip` 解压后手动加载。

网页翻译只翻正文段落和标题，导航、按钮、表格标签、ID 这类界面文字不翻。悬浮按钮可以上下拖动。使用时 Banana 需要在运行（Safari 会自动尝试拉起；Chrome 在 App 未运行时由扩展直接调用云端 API）。

## 设置项

本地模型下载 / 删除 / 是否常驻内存、切换云端的字数阈值、云端 API、源语言与目标语言、翻译风格、两个全局快捷键、浮窗外观（多套玻璃预设与自定义配色）。

## 已知限制

- 不支持 PDF 翻译（1.0.2 起移除），PDF 里的内容请用截图翻译。
- 网页全文翻译需要配置云端 API，不使用本地模型。
- 截图识别默认覆盖中、英、日、韩及主要欧洲语言；阿拉伯语截图需要先在设置里把源语言固定为阿拉伯语。
- 网页译文不保留行内链接和加粗样式（原文保持不变）。
- 没有自动更新，新版本请到 Releases 手动下载。

## 从源码构建

需要 [XcodeGen](https://github.com/yonaskolb/XcodeGen)，以及带 macOS 27 SDK 与 Metal Toolchain 的 Xcode（`xcodebuild -downloadComponent MetalToolchain`）。

```bash
scripts/build.sh build Debug CODE_SIGN_IDENTITY=-   # 本地未签名构建
scripts/build.sh test Debug CODE_SIGN_IDENTITY=-    # 单元测试
node --test WebExtension/tests/*.test.js            # 扩展测试
```

用自己的开发者账号签名时，把 `project.yml` 里的 `DEVELOPMENT_TEAM` 以及 App Group（`project.yml` 两处和 `SettingsStore.appGroup`）里的团队 ID 换成自己的。更多说明见 [AGENTS.md](AGENTS.md)，设计文档见 [docs/](docs/)。

## 致谢

[MLX Swift LM](https://github.com/ml-explore/mlx-swift-lm) · [Hy-MT2](https://github.com/Tencent-Hunyuan/Hy-MT2) · [swift-huggingface](https://github.com/huggingface/swift-huggingface) · [swift-transformers](https://github.com/huggingface/swift-transformers) · [PDF.js](https://github.com/mozilla/pdf.js)

## 许可

[MIT](LICENSE)
