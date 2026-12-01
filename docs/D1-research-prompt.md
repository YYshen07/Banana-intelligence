# D1 查证 prompt

把下面整段贴给带联网搜索的模型（或据此自己搜）。本机自检命令：`swift scripts/check-fm.swift`。

```
我有一台国行 MacBook Pro（Model Number 以 CH/A 结尾，M5 Pro），系统 macOS 27.3 beta 2（build 26C5047e）。
系统设置里 Apple 智能已可开启并正常使用。但第三方开发者 API 不可用：

- FoundationModels 的 SystemLanguageModel.default.availability 返回 .unavailable(.deviceNotEligible)
- PrivateCloudComputeLanguageModel().availability 同样返回 deviceNotEligible
- Apple 自带的 fm CLI 也报 deviceNotEligible（参考 github.com/Arthur-Ficial/apfel/issues/592）
- /private/var/db/eligibilityd/eligibility.plist 中：
  OS_ELIGIBILITY_DOMAIN_GREYMATTER answer = 4（eligible）
  OS_ELIGIBILITY_DOMAIN_FOUNDATION_MODELS answer = 2（not eligible），status 为 OS_ELIGIBILITY_INPUT_DEVICE_REGION_CODE = 2

请帮我查证并给出信息来源链接：
1. Apple 是否官方说明过 Foundation Models framework（第三方 App 调用端侧模型）在中国大陆设备上的可用性？是暂未开放、永久不开放，还是随 27.3 正式版开放？
2. macOS 27.3 后续 beta（beta 3 及以后）或 iOS 27.3 国行 iPhone 上，SystemLanguageModel.availability 是否已经返回 .available？有没有开发者实测报告？
3. 国行设备上 Apple 智能的生成能力由阿里 Qwen 提供，第三方 FoundationModels API 在国行是否会走不同的模型或需要额外的备案/entitlement？
4. OS_ELIGIBILITY_DOMAIN_FOUNDATION_MODELS 这个 eligibility 域的判定条件是什么（设备区域码 / 账号地区 / 定位 / 语言）？有没有合规的方式让它变为 eligible（比如更改地区、Siri 语言设置）？
5. 如果确认国行长期不可用，Apple 官方对开发者推荐的替代方案是什么（Translation framework、LanguageModel 协议接入第三方模型等）？

请区分「Apple 官方文档/公告」「媒体报道」「开发者社区实测」三类来源，并标注每条信息的日期。
```
