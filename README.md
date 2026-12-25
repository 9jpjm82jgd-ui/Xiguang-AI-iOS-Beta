# 汐光回信 Beta · Xiguang AI for iOS

## 更新公告

### 2026-12-25 · 汐光回信 Beta 2.0.1 · 自适应搜索

在 DeepSeek 聊天输入框点按搜索菜单，即可切换三种模式。原来开启智能搜索的用户默认使用自动模式，关闭的用户保持禁止搜索。

- **自动搜索**　模型可按需联网。遇到“联网查一下”“你确定？”等部分明确指令或追问，客户端会先检索再回答。
- **强制搜索**　每轮先检索。未取得有效结果时会提示重试，避免把未经核实的回答当成搜索结论。
- **禁止搜索**　同时关闭网页搜索和链接读取。仍可参考本机已有的对话资料。

连续追问时，客户端会附上近期独立检索的摘要、来源与检索时间。模型自行联网时，客户端只保留可用的来源线索，不能保证恢复网页原文。

本次改动仅覆盖 DeepSeek 主聊天，多模型实验室的接口和行为保持不变。

**隐私与费用**　部分短追问会带上前一条问题的前 100 个字符作为搜索词。搜索可能另行计费，模型费用估算不含独立搜索费用。

**安装**　请下载 `DeepSeekAPI-unsigned.ipa` 并自行签名。重签时请保留独立标识 `com.xiamumu.xiguang.beta`。本次未使用真实 API Key 做联网或真机验证。

基于[汐光回信公开版 9e2c953](https://github.com/9jpjm82jgd-ui/DeepSeek-iOS-Xiguang/tree/9e2c9534ac3e650a475d023058523973bb5ad8cc)制作的公开测试客户端，最低支持 iOS 17。独立标识为 `com.xiamumu.xiguang.beta`，重签时请保留独立标识。

主界面沿用公开版 DeepSeek 聊天。打开侧栏或输入框附件菜单，选择「多模型实验室」。新接口均未使用真实 API Key 验证，只提供临时多轮文本聊天。请先用简短、非敏感内容测试。服务商可能按请求收费，会员订阅与开发者 API 分开管理。

| 服务商 | 默认模型 ID | 实验室可选原生参数 |
| --- | --- | --- |
| OpenAI | gpt-5.4 | none / low / medium / high / xhigh |
| Claude | claude-opus-4-6 | low / medium / high / max |
| Gemini | gemini-3-flash-preview | minimal / low / medium / high |
| Grok | grok-4.3 | 默认 |
| MiniMax 国内 | MiniMax-M2.5 | 默认 |
| 豆包 | doubao-seed-2-1-pro-260915 | minimal / low / medium / high |
| Kimi 国内 | kimi-k2.5 | enabled / disabled |

- 只发送服务商原生参数。切换模型 ID 后，未知模型使用官方默认。预设可能受地区、权限或下线影响。
- 密钥按域名分开保存在本机钥匙串，可在对应页面删除。当前临时对话随每次发送提交给选中的服务商。切换模型、服务商或退出页面后清空。不会导入主界面历史，不自动重试。
- 实验室采用非流式请求。Token 取自返回字段，缺失显示「—」，不套用 DeepSeek 价格。主界面的搜索、附件、语音和费用估算只用于 DeepSeek。
- 不含私有版代码、工作模式或自定义多代理推理。暂未接入 Muse 和可灵。

## 构建与反馈

Actions → Check Xiguang Beta 运行离线请求与响应样例，随后构建未签名真机 IPA。成功后下载 Xiguang-Beta-unsigned 并解压外层 ZIP，自行签名。标记发布的构建会在 Releases 提供预发布 IPA。也可在 Xcode 26 或更新版本打开 DeepSeekAPI.xcodeproj。

反馈请在 Issues 提供提交号、iOS 版本、模型 ID、推理选项、HTTP 状态与脱敏的复现步骤。请勿上传密钥、原始请求头、私人对话或未经处理的日志。
