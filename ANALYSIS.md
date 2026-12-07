# VS Code Insiders Copilot / Agent / AI 精简分析

分析对象：`Contents/`（macOS 版 VS Code Insiders `1.150.0-insider`）。
目标：找出 Copilot / Agent / AI 相关的内置扩展和运行文件，并在不破坏普通编辑功能的前提下尽可能删除。

## 结论

默认模式可删除约 **568 MiB**（`Contents/Resources/app` 从 926 MiB 降到约 358 MiB）：

| 项目 | 大小 | 说明 |
|---|---:|---|
| `node_modules.asar.unpacked/@microsoft/copilot-sdk-*` | 471.0 MiB | Copilot SDK 的 x64/arm64 原生 runtime、tgrep、ripgrep、认证 dylib、schema 等 |
| `out/vs/sessions` | 46.5 MiB | 独立 Agents 窗口：26 MiB JS、2.5 MiB CSS、19 MiB chat 背景、skills |
| `extensions/copilot` | 41.0 MiB | GitHub Copilot Chat 内置扩展（`dist/extension.js`、tree-sitter wasm、tiktoken） |
| `out/vs/platform/agentHost` | 6.4 MiB | Agent Host utility process，Copilot SDK 桥接 |
| `out/vs/workbench/contrib/agentsVoice` | 1.8 MiB | voice agent 示例音频 |
| `out/vs/workbench/contrib/chat` | 860 KiB | Chat UI 的 chat pet 素材 |
| `extensions/TypeScriptTeam.jsts-chat-features` | 424 KiB | JS/TS chat 功能（language model tools） |
| `out/vs/platform/localTranscription` | 180 KiB | 端侧听写 / 语音转文字 runtime |
| `extensions/prompt-basics` | 36 KiB | `.prompt` / instructions 文件语言支持 |
| **合计** | **约 568 MiB** | 不含 `--aggressive` 的可选清理 |

`--aggressive` 额外清理 Mermaid 扩展（19.4 MiB，含 chat output renderer）、AI 欢迎页插画、以及约 856 KiB 的 AI 专用 CSS，总计约 **589 MiB**。

## 包结构

```
Contents/                          ~1.5 GiB
├── Frameworks/                    502 MiB（Electron/Chromium，未动）
└── Resources/
    ├── app/                       926 MiB
    │   ├── out/                   108 MiB
    │   │   ├── vs/workbench/workbench.desktop.main.js   25.6 MiB（主 workbench bundle）
    │   │   ├── vs/sessions/       47.6 MiB（Agents 窗口）
    │   │   ├── vs/platform/agentHost/                    6.6 MiB
    │   │   ├── vs/platform/localTranscription/           180 KiB
    │   │   └── vs/workbench/contrib/{chat,agentsVoice}   2.7 MiB（媒体）
    │   ├── extensions/            132 MiB
    │   │   ├── copilot/           42.0 MiB
    │   │   ├── mermaid-markdown-features/ 19.8 MiB
    │   │   ├── microsoft-authentication/  14.4 MiB
    │   │   └── ...                其他语言/主题/调试扩展
    │   ├── node_modules.asar      59.6 MiB（受 ElectronAsarIntegrity 保护）
    │   └── node_modules.asar.unpacked/ 540 MiB
    │       └── @microsoft/copilot-sdk-darwin-{x64,arm64}/ 471 MiB
    └── *.lproj/                   本地化资源
```

## 明确属于 AI / Copilot / Agent 的文件

### 1. 内置扩展

| 路径 | 处理 | 原因 |
|---|---|---|
| `extensions/copilot` | 删除 | GitHub Copilot Chat 本体；包含 agent、chat、inline completion、MCP、prompt/skill 等 |
| `extensions/TypeScriptTeam.jsts-chat-features` | 删除 | 仅服务 JS/TS chat 的 language model tools / skills |
| `extensions/prompt-basics` | 删除 | 仅为 `prompt` / `instructions` 文件提供语言支持 |

`extensions/copilot` 内部的大头：

- `dist/extension.js` 18.5 MiB
- `dist/tree-sitter-*.wasm` 约 20 MiB
- `dist/o200k_base.tiktoken` + `cl100k_base.tiktoken` 约 2.3 MiB
- `assets/prompts/skills/*`、walkthrough 资源等

### 2. Agents 窗口与 Agent Host

| 路径 | 处理 | 原因 |
|---|---|---|
| `out/vs/sessions` | 删除 | 独立 Agents 窗口入口、26 MiB bundle、chat 背景、skills、sessions CSS |
| `out/vs/platform/agentHost` | 删除 | `agentHostMain.js` 6.05 MiB，负责启动 Copilot SDK / agent 进程 |
| `out/vs/platform/localTranscription` | 删除 | 端侧听写模型 runtime，属于语音 AI 功能 |

`sessions` 目录本身不被主 workbench 引用；删除后主窗口仍可启动，只是“打开 Agents 窗口”入口不可用。

### 3. Chat / Voice 媒体

| 路径 | 处理 | 原因 |
|---|---|---|
| `out/vs/workbench/contrib/chat` | 删除 | 仅 chat pet 的 png/spritesheet/hats，860 KiB |
| `out/vs/workbench/contrib/agentsVoice` | 删除 | voice agent 的多语言 mp3 示例，1.8 MiB |

### 4. Copilot SDK 原生负载

`node_modules.asar.unpacked/@microsoft/` 下只有两个目录：

- `copilot-sdk-darwin-x64` 248 MiB
- `copilot-sdk-darwin-arm64` 224 MiB

其中主要是：

- `prebuilds/darwin-*/runtime.node`（x64 189.5 MB、arm64 185.7 MB）
- `tgrep/bin/*/tgrep`
- `ripgrep/bin/*/rg`
- `prebuilds/*/libMicrosoftAuthClientCore.dylib`
- `schemas/*.json`、`copilot-sdk/*`、`plugins/browser-use/*`、`plugins/autoimprove/*`

删除整个 `@microsoft/copilot-sdk-*` 目录即可回收 471 MiB。注意不要删除整个 `@microsoft` 目录以外的包：`@microsoft/1ds-*`、`applicationinsights`、`dev-tunnels-*` 仍在 `node_modules.asar` 内，和遥测/远程有关。

## AI 相关但属于通用功能的文件（默认保留）

这些扩展/文件里有 AI 集成，但主体是通用功能，删除会明显损失正常能力：

| 路径 | 大小 | AI 成分 | 默认策略 |
|---|---:|---|---|
| `extensions/mermaid-markdown-features` | 19.8 MiB | `chatOutputRenderers`、`languageModelTools`（Mermaid 渲染） | 保留；`--aggressive` 才删除（会失去 Mermaid 预览） |
| `extensions/markdown-language-features` | 7.1 MiB | `prompt` / `chatagent` / `skill` 语言 ID、`agentEditorComments` | 保留（通用 Markdown 预览） |
| `extensions/ipynb` | 264 KiB | `notebook.cellOutput.addToChat` | 保留（Notebook 支持） |
| `extensions/git` | 1.6 MiB | `git.addAICoAuthor`、agentsWindow 配置 | 保留（Git 支持） |
| `extensions/github` | 248 KiB | `chatSessionsProvider` API proposal | 保留（GitHub 集成） |
| `extensions/github-authentication` | 368 KiB | `defaultChatAgent.providerExtensionId` 也指向它 | 保留（GitHub 登录/PR 等） |
| `extensions/microsoft-authentication` | 14.4 MiB | Copilot 企业登录也会用 | 保留（Microsoft 账户/设置同步） |
| `extensions/configuration-editing` | 小 | `chatLanguageModels.json` schema | 保留 |
| `extensions/terminal-suggest` | 1.7 MiB | 无 AI，纯 shell 补全 | 保留 |
| `extensions/simple-browser` | 220 KiB | 通用内嵌浏览器 | 保留 |

## 无法安全删除的核心残留

### 1. `workbench.desktop.main.js` 里的 chat 代码

`out/vs/workbench/contrib/chat` 只有媒体文件；Chat UI 的 JS 已经打进 `out/vs/workbench/workbench.desktop.main.js`（25.6 MiB）。这是 esbuild 风格的单文件 bundle，没有可靠的模块边界，直接按字符串删除会破坏启动。脚本因此：

- 删除 chat 的独立媒体/扩展/Agent 运行时；
- 保留主 bundle；
- 通过 `product.json` 去掉 AI 推荐、策略、API proposal、agent SDK 配置；
- 依赖 VS Code 自身的 `chat.disableAIFeatures` 迁移逻辑：内置 chat 扩展不可用时，代码会尝试把该设置置为 `true`。

如果仍希望彻底隐藏 AI UI，可在用户设置中显式加入：

```json
{ "chat.disableAIFeatures": true }
```

### 2. `workbench.desktop.main.css` 的 AI 样式

2.3 MiB 中有约 876 KiB 选择器与 `chat` / `copilot` / `agent-sessions` / `voice` / `dictation` 相关。`--prune-css`（或 `--aggressive`）会按顶层 CSS 规则删除这些选择器，保留通用样式。测试中 CSS 从 2,370,685 字节降到 1,494,093 字节，括号平衡。

### 3. `node_modules.asar` 内的 AI 包

`node_modules.asar` 里仍有约 16 MiB 的 AI 包：

- `@microsoft/copilot-sdk`（JS 层，约 4.7 MiB）
- `@vscode/copilot-api`（约 45 KiB）
- `foundry-local-sdk`（约 160 KiB）
- `playwright-core`（约 10.8 MiB，agent browser-use 用）

**脚本不改写 `node_modules.asar`**，因为 `Contents/Info.plist` 的 `ElectronAsarIntegrity` 记录了它的 SHA-256；改写 asar 需要同时更新 `Info.plist` 并重新签名，风险高。大头的 471 MiB 原生 runtime 是 unpacked 的，删除它不影响 asar 文件本身。

> 当前这份包的 asar SHA-256 与 `Info.plist` 记录并不一致（可能是解包/重打包造成）。脚本不会进一步改 asar，只会在结束时报告 asar 是否保持不变。

## product.json 的处理

脚本会保留 `defaultChatAgent` 对象（核心代码里有少量未加 `?.` 的读取，直接删除可能让扩展视图报错），但会把可选 AI 面清空：

- `chatParticipantRegistry` → `""`
- `chatSessionRecommendations` → `[]`
- `chatPlanAwarenessTerminalAgents` → `[]`
- `builtInExtensionsEnabledWithAutoUpdates` → `[]`
- `sessionsWindowAllowedExtensions` → `[]`
- `copilotVersions` / `agentSdks` / `dictationRuntime` / `aiConfig` → `{}`
- `voiceWsUrl` → `""`
- 删除 `aiGeneratedWorkspaceTrust`
- 删除 Copilot / Codex / Foundry / chat-customizations 的 `extensionEnabledApiProposals`
- 删除 Copilot 的 `extensionRecommendations`、`extensionsForceVersionByQuality`、`languageExtensionTips`、`remoteDefaultExtensionsIfInstalledLocally`、`trustedExtensionAuthAccess`、`extensionConfigurationPolicy`、`extensionProperties`
- 从 `builtInExtensions` 删除 `TypeScriptTeam.jsts-chat-features`
- 从 `checksums` 删除 `vs/sessions/*`
- CSS 被裁剪时更新 `workbench.desktop.main.css` 的 checksum

`--aggressive` 还会删除 `extensionsGallery.accessSKUs` 中的 `copilot_*`、外部 AI 扩展的 API proposal，以及 `ms-toolsai.prompty` 推荐。

## 脚本用法

```zsh
# 1. 先干跑，确认清单和大小
./debloat-vscode.zsh --app /Applications/Code.app

# 2. 实际精简（先备份被删除/修改的文件）
./debloat-vscode.zsh \
  --app /Applications/Code.app \
  --apply \
  --backup ~/vscode-debloat-backup

# 3. 更激进：额外删除 Mermaid、AI 欢迎图，并裁剪 AI CSS
./debloat-vscode.zsh \
  --app /Applications/Code.app \
  --apply --aggressive \
  --backup ~/vscode-debloat-backup \
  --resign
```

选项：

- `--apply`：真正修改；默认 dry-run。
- `--backup DIR`：把删除的目录/文件移动到 `DIR/<timestamp>/`，把修改前的 `product.json` / CSS 复制过去。
- `--aggressive`：额外删除 Mermaid 扩展、AI 欢迎页插画，并启用 CSS 裁剪。
- `--prune-css`：只裁剪 AI CSS，不启用其他 aggressive 项。
- `--no-product-patch`：不改 `product.json`。
- `--resign`：macOS 上用 ad-hoc 签名重新签 `.app`。
- `--yes`：非交互确认。

## 风险与注意事项

1. **代码签名会失效**。任何文件删除/修改都会破坏原签名。macOS 上建议加 `--resign`，或手动：
   ```zsh
   codesign --force --deep --sign - "/Applications/Code.app"
   ```
2. **先在副本上试**。可以复制 `.app` 后对副本运行，确认能启动再处理正式安装。
3. **`--aggressive` 会失去 Mermaid 预览**；默认模式保留。
4. **Agents 窗口、听写/语音、chat pet、Copilot 会不可用**；默认模式不影响普通编辑、终端、Git、语言服务等。
5. **主 bundle 内的 chat 代码仍在**。脚本的目标是删除独立 AI 载荷和扩展，不是把 25.6 MiB 的 workbench bundle 重新 tree-shake。
6. **`node_modules.asar` 不被改写**。保留约 16 MiB 的 AI JS 包，换取 asar 完整性不被破坏。
7. `product.json` 修改会影响扩展推荐/策略；`--backup` 会保存原文件。

## 验证记录

- `zsh -n debloat-vscode.zsh` 通过。
- 真实包 dry-run：默认模式报告 `would reclaim about 568.2 MiB`。
- 假 app 上 `--apply --aggressive` 测试：目标目录全部删除；备份目录保留 16 个文件；`product.json` 可被 `json.load` 解析；CSS 裁剪后括号平衡；CSS checksum 与 `product.json` 一致。
- CSS 裁剪：`2,370,685 -> 1,494,093` 字节（约 856 KiB）。
- `product.json`：aggressive 模式 51 项变更；默认模式去掉 Copilot/Codex/Foundry 的推荐与 API proposal，但保留 `accessSKUs`。
- asar：脚本前后 hash 不变；与 `Info.plist` 的对比会单独报告。
