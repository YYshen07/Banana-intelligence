# 模型打包、分发与用户下载体验设计方案

> 状态：设计讨论稿 v0.1（2026-11-30）  
> 目标：在**保持 `Banana.app` 本体极轻（< 15 MB）**的前提下，让普通 macOS 用户（尤其是中国大陆用户）**零命令行、无痛一键下载、安全校验、低心智负担地使用本地 MLX 模型**。

---

## 1. 核心设计原则

1. **App 本体与模型权重彻底解耦**：
   - 绝不把 GB 级 `.safetensors` 打进 `.app` / `.dmg`。
   - 原因：GitHub Release 单文件上限（2 GB）、Apple 公证（Notarization）耗时暴增、每次 App 小版本更新都让用户重下几 GB 完全不可接受。
   - **目标体积**：`Banana.dmg` 仅含 Swift 应用 + MLX Metal Shader，控制在 **10–15 MB**。
2. **对用户隐藏底层技术细节**：
   - 用户不需要知道什么是 Hugging Face、什么是 safetensors、什么是 4-bit 量化。
   - 界面上只呈现清晰档位：**「极速默认（1.0 GB）」 / 「专业精翻（4.2 GB）」** 等，按本机内存自动推荐。
3. **国内/海外开箱即用，不依赖用户配代理**：
   - 这是开源 macOS 本地 AI 工具最容易劝退用户的环节，必须把**多源镜像 + 断点续传**当成一等公民来设计。

---

## 2. 模型托管与分发源方案对比

| 方案 | 优点 | 缺点 | 适用阶段 |
|---|---|---|---|
| **A. Hugging Face Hub 直连** | 官方源、与 `mlx-swift-lm` 天然对接 | 中国大陆无代理无法直连 | 海外用户默认 |
| **B. `hf-mirror.com` 镜像** | 完全兼容 HF API 协议，只需改 Base URL，免维护 | 第三方公益镜像，偶发限速或波动 | 国内直连兜底 |
| **C. ModelScope（魔搭社区）** | 国内满速直连（阿里 CDN），极稳定，支持公开托管 MLX 权重 | 需要我们把精选的 2–3 个模型同步/转存到自己的魔搭命名空间，且 URL 结构略有不同 | **国内用户主力推荐** |
| **D. GitHub Releases 附件** | 零成本、跟随仓库发布 | 单文件 2 GB 上限（1.8B 可以，4B/7B 需分卷），国内直连不稳定 | 仅适合小模型备选 |
| **E. 自建对象存储 + CDN（Cloudflare R2 / 阿里云 OSS）** | 速度最稳、完全可控、支持统计 | 有流量费（R2 出口免费但国内速度一般；国内 OSS 有下行流量费） | 后期用户量上来后再考虑 |

### 推荐的分发架构：**远端轻清单（`models.json`）+ 多镜像源自动路由**

App 内置一份默认清单（并支持从 GitHub Raw / CDN 拉取最新清单，无需发版即可修地址或上新模型）：

```json
{
  "schema_version": 1,
  "models": [
    {
      "id": "hy-mt2-1.8b-4bit",
      "display_name": "极速翻译 · Hy-MT2 1.8B",
      "tier": "fast",
      "size_bytes": 1020000000,
      "min_ram_gb": 8,
      "recommended_ram_gb": 16,
      "extra_eos_tokens": [],
      "sources": [
        { "name": "ModelScope (国内高速)", "type": "modelscope", "repo": "yanyu/Hy-MT2-1.8B-4bit" },
        { "name": "HF Mirror (国内镜像)", "type": "hf", "endpoint": "https://hf-mirror.com", "repo": "mlx-community/Hy-MT2-1.8B-4bit" },
        { "name": "Hugging Face (官方)", "type": "hf", "endpoint": "https://huggingface.co", "repo": "mlx-community/Hy-MT2-1.8B-4bit" }
      ]
    }
  ]
}
```

* **自动选源策略**：下载前并发对各源发一个轻量 `HEAD` 探测（超时 1.5s），自动选择连通且延迟最低的源；同时在设置页提供手动切换（自动 / 国内镜像 / Hugging Face / 自定义代理）。
* **模型元数据集中管理**：像 `TranslateGemma` 的 `extra_eos_tokens: ["<end_of_turn>"]`、专用 Chat Template 标识等直接写在清单里，**避免硬编码踩坑**。

---

## 3. 本地存储布局与缓存复用

### 存储目录选型
* **默认路径**：`~/Library/Application Support/BananaIntelligence/Models/<model-id>/`
  - 优点：路径清晰、不污染全局隐藏目录、方便设置页显示“一键打开模型文件夹 / 一键清理”。
* **进阶兼容（极客友好）**：
  - 自动探测 `~/.cache/huggingface/hub/models--mlx-community--...`，若本机已通过其他工具下载过同款权重，直接软链或就地复用，**零重复下载**。
  - 支持用户**拖入本地文件夹**（导入离线下载好的 MLX 模型目录）以及**修改存储位置**（例如外置 SSD）。

### 原子下载与完整性校验（防半截损坏）
1. **下载前检查**：检查目标磁盘剩余空间是否 ≥ `model.size_bytes * 1.3`，不足则明确提示。
2. **断点续传**：使用 `URLSessionDownloadTask` / HTTP `Range` 请求下载到临时目录 `<model-id>.downloading/`，中途断网/关机重启后可无缝续传。
3. **完整性校验**：每个文件核对 `size` + `SHA-256`（HF/ModelScope API 均提供 LFS sha256），全部校验通过后再原子 `rename` 到正式目录 `<model-id>/`。
4. **卸载干净**：删除模型时先 `evict()` 释放显存，再删除整个目录并立刻释放磁盘空间。

---

## 4. 用户首次使用与日常内存体验（UX 设计）

### 4.1 首次启动引导（Onboarding）
1. App 启动后自动检测：
   - 芯片是否为 Apple Silicon（M1–M5）
   - 本机统一内存容量（`ProcessInfo.processInfo.physicalMemory`）
2. 给出极简卡片推荐：
   - **所有 Mac 默认推荐**：下载「极速翻译 · 1.0 GB」（预计 20–40 秒，支持后台下载）。
   - **同步提供入口**：「先填 OpenAI 兼容 API 立即使用」——即使模型还在下载，用户也能立刻开始划词翻译。
3. 首次使用划词/截图时若未下载完成，液态玻璃浮窗内直接展示优雅的下载进度条（或自动走已配置的在线 API 兜底）。

### 4.2 内存与电量自适应策略（结合本次离电实测痛点！）
刚才在离电状态下实测发现：常驻 1.0 GB 很轻，但大参数模型在离电时功耗和速度都会受影响。因此建议加入**电量感知策略**：

| 场景 | 策略 |
|---|---|
| **极速常驻档（1.8B，~1.0 GB）** | 菜单栏启动后后台静默加载 + 1-token 预热，默认常驻实现 **25ms 首字延迟**；提供菜单栏「立即释放内存」开关 |
| **本地精翻档（7B，~4.2 GB）** | 按需加载，**闲置 10 分钟自动 `evict()` 释放内存** |
| **低电量 / 离电保护（可选开关）** | 监听 `IOPSCopyPowerSourcesInfo`：当电量 < 20% 或开启低电量模式时，自动暂停大图/大模型加载，优先使用 1.8B 或已配置的在线 API |

---

## 5. 已确认结论（2026-12-01）

1. **下载源**：v1 仅支持 **Hugging Face 本站（`huggingface.co`）** 与 **国内镜像（`hf-mirror.com`）** 两种选择，不做 ModelScope 转存或额外 CDN 维护。
2. **首版模型范围**：v1 仅提供 **`mlx-community/Hy-MT2-1.8B-4bit`（~1.02 GB）**，设置页支持下载、删除缓存、是否常驻后台开关，以及超过多少字自动切云端 OpenAI API 的字数阈值配置。
3. **架构可扩展**：模型清单采用数据驱动，后续若需开放 `Hy-MT2-7B-4bit` 等模型可无缝新增。
