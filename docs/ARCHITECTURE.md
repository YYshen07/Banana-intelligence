# Banana Intelligence — 架构与规划

> 状态：草案 v0.4（2026-12-01，已根据 220-Case Benchmark 切换为纯 MLX + 在线 API 架构）。决策记录见 [DECISIONS.md](./DECISIONS.md)，模型评测见 [MLX-BENCHMARK.md](./MLX-BENCHMARK.md)，模型分发见 [MODEL-DISTRIBUTION.md](./MODEL-DISTRIBUTION.md)。

## 1. 目标

用一个原生、极轻的 macOS 应用替代 Bob + 沉浸式翻译，只做三件事：

| 场景 | 触发 | 呈现 |
|---|---|---|
| 划词翻译 | 全局快捷键（可自定义） | 光标旁浮窗，流式输出 |
| 截图翻译 | 全局快捷键 → 框选 | 同一浮窗出译文，复制按钮左边的按钮切换到可选中的 OCR 原文（C25），可自动复制原文 / 译文（C26） |
| 网页全文翻译 | 浏览器扩展按钮 / 快捷键 | 双语对照（译文插在原文段落下方） |
| 浏览器内 PDF | — | 已撤回（C22） |

**平台**：仅 macOS。

**明确不做**：输入翻译窗口、TTS、词典、多引擎并排对比、插件系统、自定义 prompt、
模型参数调节、网页输入框翻译、视频字幕、翻译历史、账号/同步。

### 现状基线（本机实测）

| | Bob 1.13.0 | 沉浸式翻译 1.11.4 | 目标 |
|---|---|---|---|
| 常驻内存 | 136 MB | — | < 40 MB |
| 包体 | 20 MB | 4.4 MB | < 5 MB |
| 注入网页的 JS | — | 3.2 MB（content_script 2.0 MB + content_start 1.3 MB） | < 20 KB，无构建步骤 |
| 第三方依赖 | 多 | 多 | 0 |

## 2. 环境与关键事实（已验证）

- 机器：MacBook Pro M5 Pro / 64 GB，国行（`CH/A`），macOS 27.3 beta2 (26C5047e)，Xcode 27.2，Swift 6.4。
- 签名：已有 `Developer ID Application: Yan Yu (8GSUX2RHW8)`，可公证分发。
- 浏览器：Safari、Google Chrome（另有 360Chrome）。
- **FoundationModels 在本机当前不可用**：
  - `SystemLanguageModel.default.availability` → `unavailable(.deviceNotEligible)`；
    `PrivateCloudComputeLanguageModel` 同样。
  - 原因：`/private/var/db/eligibilityd/eligibility.plist` 中系统级
    `OS_ELIGIBILITY_DOMAIN_GREYMATTER = 4`（eligible，所以系统 Apple 智能功能可用），
    但第三方 API 的独立域 `OS_ELIGIBILITY_DOMAIN_FOUNDATION_MODELS = 2`
    （not eligible，输入项 `DEVICE_REGION_CODE`）。
  - 同 build 的公开佐证：apfel issue #592，Apple 自带 `fm` CLI 也报 `deviceNotEligible`。
  - 判断：属于 beta 阶段框架未跟上区域解锁，后续 beta/正式版可能放开，但**无法保证**。
- **Translation.framework 在本机可用**：`LanguageAvailability` 报 en→zh-Hans `supported`；
  实际翻译报 `notInstalled`（英语语言包未下载，系统设置里下载即可）。
  26.4+ 提供 `.highFidelity` / `.lowLatency` 策略和批量接口。
- 端侧模型支持语言：zh-Hans / zh-Hant / en / ja / ko / de / fr / es / it / pt / nl / sv / da / nb / tr / vi。

## 3. 总体架构

```
┌──────────────────────── Banana.app（菜单栏，LSUIElement）────────────────────────┐
│  Hotkeys ─┬─ SelectionReader (AX → ⌘C 兜底) ─┐                                   │
│           └─ ScreenCapture → Vision OCR ─────┼─→ TranslationService ─→ Liquid Glass 浮窗
│                                              │        │                           │
│  Settings（模型管理 / 常驻开关 / 云端字数阈值  │   ┌────┴─────────────┐             │
│           Base URL / Key / 快捷键）           │   │ Engine (protocol) │             │
│  --native-host 模式（stdio，Chrome 拉起）─────┘   ├ MLXEngine         │ Hy-MT2-1.8B (v1)
│                                                  └ OpenAIEngine      │ /chat/completions
└──────────────────────────────────────────────────┴───────────────────┴────────────┘
        ▲ Native Messaging (stdio)                    ▲ sendNativeMessage
┌───────┴────────┐                          ┌─────────┴──────────────────┐
│ Chrome 扩展 MV3 │   ← 同一份 JS 源码 →     │ Safari Web Extension (appex)│
└────────────────┘                          └────────────────────────────┘
```

核心原则：

1. **引擎只存在于原生侧**。扩展不持有 API Key、不发翻译请求，只做 DOM 抽取与回填。
2. **一份核心代码**：`BananaCore`（SwiftPM 本地包）被 App、Safari appex 共用。
3. **一份扩展代码**：Chrome 与 Safari 共用 `content.js` / `background.js`，仅 manifest 与
   传输层（`connectNative` vs `sendNativeMessage`）有差异。
4. **无状态翻译**：每次请求新建会话，不保留对话历史，避免上下文膨胀。

## 4. 目录结构（规划）

```
Banana-intelligence/
├── project.yml                  # XcodeGen（本机已装），不提交 .xcodeproj
├── Packages/BananaCore/         # SwiftPM，纯逻辑，可单测
│   └── Sources/BananaCore/
│       ├── Engine/              # TranslationEngine 协议 + 三个实现 + EngineRouter
│       ├── Prompt/              # 固定 prompt、批量分隔协议
│       ├── Text/                # 语言检测、分块、译文解析
│       ├── OCR/                 # Vision VNRecognizeTextRequest 封装 + 子进程降级
│       ├── Config/              # AppGroup UserDefaults + Keychain
│       └── Bridge/              # 扩展消息协议（Codable）与处理器
├── App/                         # Banana.app
│   ├── BananaApp.swift          # 入口；检测 --native-host 分流
│   ├── Hotkey/                  # Carbon RegisterEventHotKey（无需权限、零依赖）
│   ├── Selection/               # AXUIElement 取选中文本
│   ├── Capture/                 # 框选截图
│   ├── Popup/                   # NSPanel + SwiftUI 浮窗
│   ├── Settings/                # 单页设置
│   └── NativeHost/              # Chrome stdio 循环 + host manifest 安装
├── SafariExtension/             # appex：SafariWebExtensionHandler → BananaCore
├── WebExtension/                # 共享 JS（无打包器）
│   ├── content.js  background.js  inject.css
│   ├── manifest.chrome.json  manifest.safari.json
│   └── icons/
├── scripts/                     # build / notarize / 打包扩展
└── docs/
```

## 5. 引擎层

```swift
public protocol TranslationEngine: Sendable {
    var isAvailable: Bool { get async }
    func translate(_ text: String, to target: Locale.Language) -> AsyncThrowingStream<String, Error>
    func translateBatch(_ texts: [String], to target: Locale.Language) async throws -> [String]
}
```

| 引擎 | 实现 | 特点 | 适用 |
|---|---|---|---|
| `MLXEngine` | `mlx-swift-lm`（`MLXFoundationModels` / `MLXLanguageModel`，v1 默认 `mlx-community/Hy-MT2-1.8B-4bit`） | 端侧、离线、零审查；M5 Pro 实测 TTFT 26–74ms、Decode 94–143 tok/s、显存 1.0–1.3 GB；架构支持后续扩展其他可下载模型 | 划词 / 截图 / 短中段网页 |
| `OpenAIEngine` | `POST {baseURL}/chat/completions`，`stream: true` | 适合超长文本与网页大段补位；需联网 | 超过设置字数阈值自动补位 / 用户显式选择 |

- `EngineRouter`：按「用户配置 + 字数阈值 + 可用性」路由：
  - 若文本字符数 **≤ 设置页「云端 API 字数阈值」**（且本地 MLX 模型已下载）→ 走 `MLXEngine`。
  - 若文本字符数 **> 阈值**（且已配置 OpenAI 兼容 API）→ 自动走 `OpenAIEngine` 补位；未配置云端 API 时仍由本地 `MLXEngine` 分段处理。
  - **后台常驻开关**：设置页可配置「模型常驻内存」（开启 = 启动预热常驻实现秒出；关闭 = 用完/闲置自动 `evict()` 释放内存）；并支持一键删除本地模型缓存。
- OpenAI 请求体只发 `model` / `messages` / `stream`，其余参数一律不传（用服务端默认值）。
  超时 30 s，失败重试 2 次（指数退避），仅对网络错误与 5xx/429 重试。
- 配置项：本地模型下载/删除、后台常驻开关、云端 API 切换字数阈值、OpenAI Base URL / API Key（Keychain）/ Model、源语言默认规则、3 个快捷键。

### 固定 Prompt（草案）

```
System:
You are a translation engine. Translate the user's text into {target}.
Output only the translation: no explanations, no quotes, no notes.
Preserve line breaks, numbers, code, URLs and proper nouns as they are.

User:
{text}
```

批量（网页）在 system 末尾追加：

```
The input contains multiple segments separated by lines of "%%". Translate each segment
independently and keep the same number of segments, separated by the same "%%" lines.
```

返回段数与输入不一致时，该批次退化为逐段请求。

### 语言规则

- 源语言：默认「自动检测」（`NLLanguageRecognizer`），浮窗与扩展弹窗各有一个源语言下拉可手动指定
  （自动检测对短词、混排文本容易判错时使用）。列表 = 端侧模型支持的语言。
- 目标语言：按规则，源是中文 → 英文；否则 → 简体中文。无目标语言选择 UI。

## 6. 划词翻译

1. 快捷键（Carbon HotKey）触发。
2. 取选中文本：`AXUIElementCopyAttributeValue(focused, kAXSelectedTextAttribute)`；
   失败（Electron / 部分网页）则模拟 ⌘C，读取后**恢复原剪贴板**。
3. 光标旁弹出 `NSPanel`（non-activating，不抢焦点），流式渲染译文。
4. Esc / 点击外部关闭；⌘C 复制译文。

快捷键在设置页可改（录制控件自写，约 80 行，不引第三方库）。

权限：辅助功能（Accessibility）。v1 不做「选中即出图标」（需常驻事件监听，偏重、打扰）。

## 7. 截图翻译

1. 快捷键 → 调用系统 `/usr/sbin/screencapture -i -x <tmp>`（原生十字框选 UI，零自绘代码）。
2. Vision `VNRecognizeTextRequest`（accurate，固定语言列表）→ 按行合并成段；进程内识别出错时改用子进程 `Banana --ocr <file>` 识别（见下方「截图 OCR 降级」）。
3. 送入 `TranslationService`，浮窗显示「识别原文（可折叠）+ 译文」。
4. 临时文件立即删除。

权限：屏幕录制。备选方案：ScreenCaptureKit 自绘选区（更可控但代码量大）——仅在
`screencapture` 方案体验不达标时启用。

## 8. 网页全文翻译

### 扩展侧（content.js，目标 < 20 KB）

- **触发**：工具栏按钮 / 快捷键 / 右键菜单；再次触发 = 移除译文恢复原样。
- **抽取**：遍历块级元素（`p li h1-h6 td th blockquote dd dt figcaption summary` 及只含行内内容的
  `div`）；跳过 `code pre script style textarea math svg [contenteditable] [translate=no]`；
  跳过已是目标语言的段落（CJK 字符占比判定）和过短文本。
- **懒翻译**：`IntersectionObserver`（视口 + 上下各一屏）只翻看得到的；`MutationObserver`
  处理 SPA / 无限滚动的新增节点。
- **批处理**：按字符预算（约 2 000 字符/批）打包，并发 ≤ 3。
- **回填**：在原段落后追加 `<span class="banana-tr" lang="zh-CN">`，继承原元素排版；
  加载中显示低调占位。仅双语对照，无「仅译文」模式。
- **v1 取舍**：按 `textContent` 翻译，译文中不保留行内链接/加粗（原文仍在上方可点）。
- **缓存**：页面内 Map；原生侧小型 LRU（key = hash(text, engine, target)）。

### 传输

| | Chrome | Safari |
|---|---|---|
| API | `chrome.runtime.connectNative`（长连接） | `browser.runtime.sendNativeMessage`（一问一答） |
| 原生端 | `Banana.app/Contents/MacOS/Banana --native-host`，stdio 长度前缀 JSON | appex 内 `SafariWebExtensionHandler` |
| 安装 | App 首启写入 `~/Library/Application Support/Google/Chrome/NativeMessagingHosts/<id>.json`；manifest 用 `key` 固定扩展 ID | 随 App 安装，Safari 设置中启用 |

Chrome 的 native host **复用主程序二进制**（同一签名、同一 Keychain/配置访问权），不额外造 helper。

消息协议（两端一致）：

```jsonc
// → native
{ "id": 1, "type": "translateBatch", "texts": ["...", "..."], "target": "zh-Hans" }
// ← native
{ "id": 1, "ok": true, "translations": ["...", "..."] }
{ "id": 1, "ok": false, "error": { "code": "engine_unavailable", "message": "..." } }
```

### 浏览器内 PDF

已撤回（C22），不在产品范围内。

## 9. 配置与安全

- 配置存 App Group `UserDefaults`（App 与 Safari appex 共享）；API Key 存 Keychain。
- 扩展永远拿不到 API Key；Chrome host manifest 的 `allowed_origins` 只允许本扩展 ID。
- 不采集任何数据，无遥测，无自动更新框架（v1 用 GitHub Releases 手动更新）。
- 日志用 `os.Logger`，不记录原文/译文内容。

## 10. 分发

- macOS App：Developer ID 签名 + 公证，主 App 不沙盒（AX 与 `screencapture` 需要）；
  Safari appex 按系统要求沙盒。GitHub Releases 发 `.dmg`。
- Chrome 扩展：Release 附 zip（开发者模式加载）；v1 不上架 Chrome Web Store。
- 最低系统版本：macOS 27.3（仅此一档，不写 `#available` 兼容分支）。

## 11. 风险与需先做的技术验证（M0 spike）

| # | 风险 | 验证方式 | 兜底 |
|---|---|---|---|
| R1 | FoundationModels 国行持续不可用 | 每个新 beta 复测 `availability` | AppleNMT / OpenAI 兼容引擎 |
| R2 | 端侧 LLM 上下文小、网页批量慢 | 可用后测 `contextSize`、tokens/s | 网页走 NMT 或减小批次 |
| R3 | Safari appex（沙盒）与主 App 共享 Keychain 在 Developer ID 下的 entitlement 限制 | 最小 demo | appex 把请求转交主 App，或 Key 仅主 App 持有 |
| R4 | Translation.framework 在无 UI 进程（appex / `--native-host`）中的可用性与语言包下载引导 | 最小 demo（CLI 已验证 API 可调用，报 `notInstalled`） | 主 App 设置页负责下载引导 |
| R5 | Safari `sendNativeMessage` 的并发与延迟 | 实测 3 并发 × 2 000 字符 | 降并发 / 增大批次 |
| R6 | AX 取词在 Electron、Chrome 中失败率 | 实测常用 App | ⌘C 兜底 |
| R7 | 端侧 guardrail 误拒正常文本 | `.permissiveContentTransformations` 实测 | 该段回退 NMT |

## 12. 里程碑

每步单次改动 ≤ 300 行、可独立 review。

| | 内容 | 验收 |
|---|---|---|
| **M0** | 工程骨架（XcodeGen、BananaCore、空菜单栏 App、集成 `mlx-swift-lm`）+ R3 spike | 能构建、签名、启动并打包 `mlx.metallib` |
| **M1** | 引擎层：协议、`MLXEngine`（`Hy-MT2-1.8B-4bit` 下载/预热/常驻开关/删除缓存）、`OpenAIEngine`、`EngineRouter`（字数阈值路由）、固定 prompt、单测 | CLI/单测跑通本地 MLX 与在线 API 双引擎 |
| **M2** | 划词：Hotkey + SelectionReader + 极简 Liquid Glass 浮窗（选区旁弹出、失焦自动消失）+ 设置页 | 任意 App 选中文本 → 快捷键 → 秒出流式译文 |
| **M3** | 截图：screencapture + Vision OCR | 框选 → 译文 |
| **M4** | Chrome 扩展 + native host | 英文长文页面双语对照、滚动懒翻译、可撤销 |
| **M5** | Safari 扩展 | 同 M4 |
| **M6** | ~~PDF 阅读页~~（已实现后按 C22 撤回） | — |
| **M7** | 公证、dmg、README、开源发布 | 干净机器可安装使用 |

## 13. v1 实现记录（与上文草案的差异）

实现以 [DECISIONS.md](./DECISIONS.md) 为准；以下是落地时对本草案做的具体化或调整。

| 主题 | 实现 |
|---|---|
| 构建 | deployment target 27.3 需要带 `MacOSX27.3.sdk` 的 Xcode（27.3 beta）。`scripts/build.sh` 自动选择；DerivedData 放在 `~/Library/Developer/Xcode/DerivedData/Banana-build-<Xcode build>`，不放仓库内（`~/Documents` 下的测试进程会卡在文稿目录授权弹窗）。 |
| 包结构 | `Packages/BananaCore` 含两个 target：`BananaCore`（纯逻辑，无 MLX）与 `BananaMLX`（`MLXEngine`、运行时装配）。Safari appex 只链接 `BananaCore`。 |
| 引擎协议 | `translate(_ request: TranslationRequest)`，请求携带源语言、目标语言与翻译风格；`translateBatch(_:source:target:style:)`。 |
| 本地模型 | `MLXEngine` 用 `MLXLanguageModel`（`MLXFoundationModels`）管理加载 / `evict()`，推理走 `MLXLMCommon` 的 `ModelContainer.generate`；权重直接读 `~/.cache/huggingface/hub` 的 snapshot（兼容新版共享 blob 布局），下载用 `HubClient(host:)` 切换 `huggingface.co` / `hf-mirror.com`。Hy-MT2 使用官方单轮 prompt 模板与推荐采样参数，不加 system prompt。 |
| 模型清单 | `ModelCatalog.builtIn`（内置 JSON，数据驱动）：仓库、大小、prompt 家族、采样参数、额外 EOS。v1 只有 `Hy-MT2-1.8B-4bit`。 |
| 路由 | `RoutingPolicy`：本地与云端都可用时按字数阈值分流；只有一方可用时走该方；都不可用报错。网页批量不经过路由，固定走云端（`CloudOnlyEngine`，C23）。留在本地的长文本按 800 字分块顺序翻译。常驻关闭时闲置 60 秒 `evict()`。 |
| 源语言列表 | 草案中的列表是 Apple 端侧模型的语种；改为 Hy-MT2 支持的语种子集（去掉 sv / da / nb，加入 ru / th / ar）。 |
| 翻译风格 | 设置页四档：通用 / 学术严谨 / 技术文档 / 口语自然；Hy-MT2 走官方 Style 模板，云端在固定 prompt 末尾追加一句风格约束。 |
| 浮窗 | 不放源语言下拉（C16）；只有译文、流式进度、设置按钮与复制按钮（C24）。外观在设置页选择：默认系统 Liquid Glass，另有 Raycast 风格预设与自定义调色盘。 |
| 网页触发 | 悬浮香蕉按钮 / 工具栏按钮 / 右键菜单；不设快捷键（C19）。 |
| 扩展 ↔ App | 主 App 启动一个仅监听 `127.0.0.1` 的桥（随机端口 + 随机 token，写入 App Group 容器的 `bridge.json`，权限 0600）。Safari appex（沙盒）把消息转发到这个桥（R3 的兜底方案）；App 未运行时尝试拉起。Chrome native host 优先转发到正在运行的 App（共用常驻模型），App 未运行时在本进程内直接翻译。 |
| Chrome native host | Chrome 启动宿主时只传 `chrome-extension://<id>/`，不能带自定义参数；主程序检测到该参数（或 `--native-host`）即进入 stdio 模式。host 名为 `com.yanyu.banana_intelligence`（Chrome 不允许连字符）。 |
| 消息协议 | 在 `translateBatch` 之外增加 `ping`。 |
| 网页段落识别 | 按 computed display 把块内连续的文本 / 行内节点合成段落（容器里文字与子块混排也能识别）；`isProse` 按所在位置分四档门槛（标题 / 段落类标签 / 其他 / 导航侧栏），并跳过短链接簇、隐藏元素与代码；文本被原地改写（虚拟列表）时作废旧译文。 |
| 截图 OCR | 关闭 Vision 的自动语言检测，改用固定语言列表：先按中日韩列表识别，结果以拉丁文字 / 日文 / 韩文为主时再按对应语言优先重读一次。自动检测会额外加载语言识别模型，并在误判出阿拉伯文 / 天城文时现场为 Neural Engine 编译新的识别模型，单张截图会卡 15–50 秒。启动时和按下截图快捷键时后台预热模型；截图完成后浮窗立即显示「正在识别文字…」。阿拉伯语仅在设置里把源语言固定为阿拉伯语时识别。 |
| 截图 OCR 降级 | macOS 27 上长时间运行的进程里，Vision accurate 模型可能永久失效：每次识别几毫秒内就报 `CRImageReaderError error 1`（E5RT `create_precompiled_compute_operation` code 13），重启 App 前不会恢复；新进程不受影响，并复用磁盘上的 Neural Engine 编译缓存（实测 0.3 s）。因此先在进程内识别，第一次失败后本次运行内改用同一二进制的子进程 `Banana --ocr <file> [--source <lang>]`（stdout 输出 JSON 行，20 s 超时）；子进程也失败时提示用户重启 App。新 API `RecognizeTextRequest` 只有 revision 3，同样会失效；revision 2 模型较旧且只支持 8 种语言，均不采用。 |
| PDF | 已撤回（C22）。 |
