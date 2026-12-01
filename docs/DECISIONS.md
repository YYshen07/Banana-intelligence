# 决策记录

## 已确认（2026-11-30）

| # | 事项 | 结论 |
|---|---|---|
| C1 | 功能范围 | 仅 划词 + 截图 + 网页全文；不做输入窗口 / TTS / 输入框翻译 / 视频字幕 |
| C2 | 网页呈现 | 仅双语对照（译文在原文段落下方），无其他模式 |
| C3 | 外部 API | 只支持 OpenAI 兼容格式；参数全部走默认；prompt 固定 |
| C4 | 分发 | 开源到 GitHub，公开分发 |
| C5 | 网页实现 | Safari + Chrome 扩展 |
| C6 | 首选本地模型框架 | **纯 MLX 本地模型**（`mlx-swift-lm` / `MLXFoundationModels`），**不使用 `Translation.framework`**；**v1 首版仅提供 `mlx-community/Hy-MT2-1.8B-4bit`（~1.02 GB）作为默认选项**（架构支持后续按需扩展下载 7B 等模型） |
| C7 | 引擎路由、常驻与云端补位 | 1）**是否常驻后台内存**可在设置页开关（开启 = 启动预热常驻，~1 GB 实现 25ms 秒出；关闭 = 用完/闲置自动释放）；2）**多少字开始切云端 OpenAI 兼容 API** 可在设置页自定义字数阈值；3）支持设置页一键删除不用的本地模型缓存 |
| C8 | 划词触发（原 D3） | 仅全局快捷键，设置里可自定义；默认 划词 `⌥D`、截图 `⌥S`；不做选中浮标（网页全文翻译的快捷键已于 2026-12-01 取消，见 C19） |
| C9 | 网页内文件（原 D4） | 浏览器里的 PDF，v1 就要（双语） |
| C10 | 最低系统版本（原 D5） | 仅 macOS 27.3+（deployment target 27.3），直接用 27 的新 API（含原生 Liquid Glass 与 `FoundationModels.LanguageModel` 协议），不做旧系统兼容 |
| C11 | 浏览器（原 D6） | 仅 Safari + Google Chrome；Chrome 扩展 v1 走 GitHub Release zip |
| C12 | 语言（原 D7） | 保留源语言选择：默认「自动检测」，可手动指定；目标语言按规则（源为中文 → 英文，其他 → 简体中文） |
| C13 | 命名（原 D8） | `Banana Intelligence` / `com.yanyu.banana-intelligence` / MIT；仓库由 Yan 建好后告知，届时再 `git init` 关联 |
| C14 | 工程默认项（原 D9） | 见下方工程默认项（因引入 MLX，原生侧允许引入官方 `mlx-swift-lm` 及其最小依赖，浏览器扩展侧仍保持零第三方依赖与无打包器） |
| C15 | 平台 | 仅 macOS；不做 iOS / iPadOS（含 iOS Safari 扩展）/ Windows |
| C16 | 浮窗交互与视觉（2026-11-30 新增） | 1）选区附近弹出，失焦 / `Esc` 自动隐藏并消失；2）截图拉框 OCR 后直接弹出浮窗；3）极简 **macOS 27 Liquid Glass（液态玻璃）** 视觉，质感明显美观；4）浮窗不放风格/模型切换按钮，全部在设置页提前配好 |
| C17 | 模型下载源（2026-12-01 确认） | 仅支持 **Hugging Face 本站 (`huggingface.co`)** 与 **国内镜像 (`hf-mirror.com`)** 切换，不做过度复杂的第三方平台转存维护 |
| C18 | 网页悬浮按钮（2026-12-01 新增） | 网页右侧常驻一个悬浮按钮（类似沉浸式翻译），点一下翻译全文、再点恢复；工具栏按钮 / 快捷键 / 右键菜单保留 |
| C19 | 网页触发方式（2026-12-01 调整） | 取消网页全文翻译快捷键；网页翻译由悬浮香蕉按钮 / 工具栏按钮 / 右键菜单触发。Chrome 扩展由 App 设置页引导安装（开发者模式加载 App 内置的扩展目录） |
| C20 | 目标语言（2026-12-01 调整 C12） | 设置页增加「目标语言」：默认「自动」（中文 → 英语，其他 → 简体中文），也可固定为某种语言；原文已是该语言时按自动规则处理。浮窗内仍不放语言切换 |
| C21 | 最低系统版本（2026-12-01 调整 C10） | **macOS 27.0+**，仅 Apple Silicon。本地引擎依赖 `MLXFoundationModels`（要求 macOS 27），因此不向更早的系统下放，也不写 `#available` 兼容分支。曾在 1.0.0 尝试下放到 macOS 14，已撤回 |
| C22 | 聚焦小功能（2026-12-01 调整 C9） | **撤回浏览器内 PDF 双语阅读**（删除阅读页与 pdf.js），产品只保留划词、截图、网页全文三项 |
| C23 | 网页翻译引擎与范围（2026-12-01 调整 C7） | 网页全文**只走云端 API**，不使用本地模型（未配置时提示去设置页填写）；划词 / 截图仍按字数阈值分流。只翻正文段落与标题，导航、菜单、按钮、表格标签、ID、邮箱、日期等界面碎片不翻；翻译失败不在页面内留标记，只给一条提示 |
| C24 | 浮窗按钮（2026-12-01 调整 C16） | 浮窗左下角加设置按钮，右下角复制按钮只留图标 |
| C25 | 截图原文（2026-12-01 调整 C16） | 截图翻译的浮窗右上角加一个切换按钮：在译文与 OCR 识别出的原文之间切换，原文可选中，复制按钮 / `⌘C` 复制当前显示的文本。划词翻译不显示该按钮 |

## 已闭环原待确认项

### ~~D1 — FoundationModels 不可用时的兜底~~ → 已决策改用 MLX

经本机实测（M5 Pro / macOS 27.3 beta 2 国行），`SystemLanguageModel` 与 `PrivateCloudComputeLanguageModel` 即使使用正式 `Apple Development` 签名 App 仍返回 `.unavailable(.deviceNotEligible)`（`ModelManagerError 1046`）。

**最终决定**：放弃 `Translation.framework` 降级方案，本地引擎直接采用 **MLX 专用翻译小模型**（`Hy-MT2` / `TranslateGemma` 等 4-bit 模型，见 [MLX-BENCHMARK.md](./MLX-BENCHMARK.md)），超长内容由在线 OpenAI 兼容 API 补位。

## 待确认

无（v1 全部核心需求、架构、模型选型与下载源均已闭环，可直接进入 **M0 工程骨架** 阶段）。

## 工程默认项（C14，已更新）

- XcodeGen 生成工程（`project.yml` 入库，`.xcodeproj` 不入库）。
- 原生侧仅引入苹果官方 `ml-explore/mlx-swift-lm`（含 `MLXFoundationModels`、`MLXLLM`）及下载/分词最小依赖；浏览器扩展纯 JS 无打包器、零第三方依赖。
- 截图用系统 `screencapture -i`（原生框选），不自绘选区；OCR 用本地 `Vision`（`VNRecognizeTextRequest`，本机已验证支持 33 语种）。
- v1 网页译文不保留行内链接/加粗样式。
- PDF 用 pdf.js 仅随扩展分发（不进 App 包体），按需加载，不注入普通网页。
- 无自动更新（GitHub Releases 手动更新）。
