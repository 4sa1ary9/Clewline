# Clewline — 需求 v0.3（草稿）

> 2026-12-15 初稿（只做调用链路）；v0.2 改为三应用之间的枢纽，加入中转槽和 Skills 管理；v0.3 把原计划单独做的速记应用（应用一）并进来，与 Gemini 讨论后定下形态和数据方案。三应用的分工与调研见 `~/Projects/Facet/Docs/ECOSYSTEM_RESEARCH.md`。
>
> 来源标注：**用户** = 用户明确提出；**补充** = 为让需求成立而补充，用户可删改。

## 1. 产品定位

Mac 菜单栏小工具，面向本机单用户，主要应对 ADHD 的注意力分散和遗忘：想法冒出来时一个快捷键记下，看到的内容一拖送走，之后由 Facet 整理进知识库，需要时再找回来。

| 功能 | 一句话 | 阶段 |
|---|---|---|
| **速记** | 全局快捷键呼出浮窗，记下决策、灵感、总结、AI 对话金句、文章链接 | M1 |
| **中转槽** | 把记录或任何内容拖进槽、选处理时间，交给 Facet 按时处理 | M1 |
| **Skills 管理** | 把 `~/.skills` 里的 skill 一键接入或移出各个 Agent | M2 |
| **调用链路** | 看清 Claude Code、Codex、OpenCode、Antigravity 之间谁调了谁，一键跳回会话 | M3（不急） |

边界：Clewline 只负责「记下、送出、看近期」。历史检索、整理、回顾和召回都在 Facet 里做，Clewline 不加搜索、标签树或回顾页，免得变成第二个笔记软件，反而分散注意力。Agent 之间的派活仍由 Agent 自己通过 `~/.local/bin/*-worker` 完成，Clewline 不调度。

两个应用的分工：

| 应用 | 职责 |
|---|---|
| Clewline | 速记、中转槽、Skills 管理、调用链路 |
| Facet（`~/Projects/Facet`） | 知识库、学习、Agent Memory；消化投递过来的记录，负责检索与召回 |

外观与交互按 `~/.agents/guides/app-design.md`：尽可能原生、少占内存、像苹果官方应用。必须做好，但不是本计划的重点。

## 2. 形态

| 入口 | 频率 | 内容 |
|---|---|---|
| 速记浮窗 | 最高 | 全局快捷键呼出的 `NSPanel`，不切桌面、不占 Dock；只有输入框和少量可选项，没有历史列表和红点 |
| 菜单栏面板 | 高 | 拖内容到图标时展开各个槽；单击图标看最近记录和各槽的处理状态；调用链路以后作为面板里的第二页 |
| 管理窗 | 低 | Skills 矩阵和设置各用一个独立窗口，平时不出现 |

## 3. 速记（M1）

| ID | 需求 | 来源 |
|---|---|---|
| Q01 | 全局快捷键呼出浮窗，直接打字，`⌘↩` 保存并收起；`Esc` 收起，草稿保留到下次呼出 | 用户 |
| Q02 | 记录时不要求分类、标题或标签；类型可选：决策、灵感、总结、金句、链接，默认不选 | 用户 + 补充 |
| Q03 | 自动带上上下文：前台浏览器的网址与标题、选中的文字，可以一键去掉 | 补充（借鉴 Things Quick Entry） |
| Q04 | 选「决策」时，可选填候选、结论、理由、复查日期；到期由 Facet 提醒复查 | 用户（防遗忘） |
| Q05 | `⇧⌘↩` 保存的同时选槽和处理时间，等于直接投递 | 补充 |
| Q06 | 菜单栏面板列出最近 20 条记录，可以投递到槽或删除 | 补充 |
| Q07 | 手机端以后再做；先用 flomo 或 iOS 快捷指令，由 Facet 的 Agent 拉取 | 补充 |

### 3.1 本机使用和权限

- 按 `⌥⌘N` 呼出或收起速记。用 Carbon `RegisterEventHotKey` 注册组合键，无需输入监控或辅助功能。冲突时，单击菜单栏图标仍可打开速记。从菜单栏面板「⋯」→「设置…」（`⌘,`）可开启「登录时打开」。
- 选区和网页并行采集。只有链接或选中文字也能保存。保存会等待本次采集结束，成功后菜单栏图标显示约一秒对勾，不发通知。
- 没有主动输入时收起浮窗，清空自动上下文，下次重新采集。有输入时保留当时的上下文，收起或正常退出时将正文、类型、已填决策字段、复查日期和粘贴的图片存入 `~/Library/Application Support/Clewline/draft.plist`，保存成功后清除。来源、网址、网页标题和选区不随草稿写盘。切换类型保留已填决策字段。
- 用 `⌘V` 粘贴截图，保存时与拖入的文件一样写入同名附件目录。
- 保存、投递和拖放独立于上下文权限。首次访问 Vault 所在的“文稿”文件夹时，若 macOS 询问，点“允许”。之后可在系统设置 → 隐私与安全性 → [文件与文件夹](https://support.apple.com/zh-cn/guide/mac-help/mchld5a35146/mac) 中调整。
- Safari、Safari 技术预览版、Chrome、Edge、Brave 和 Chromium 通过 Apple Events 读取当前标签页。首次在对应浏览器中速记时点“允许”，或到隐私与安全性 → [自动化](https://support.apple.com/zh-cn/guide/mac-help/mchl108e1718/mac) → Clewline 勾选浏览器。可在设置里关闭。无需开启浏览器的 JavaScript 自动化。
- 选中文字只从前台应用的 `AXSelectedText` 读取。需要时到隐私与安全性 → [辅助功能](https://support.apple.com/zh-cn/guide/mac-help/mh43185/mac) 添加并开启 Clewline。未授权或应用不提供选区时跳过，不模拟复制，不改剪贴板。选区作为 Markdown 引用附在正文后面，保存前可以一键移除全部上下文。

## 4. 中转槽（M1）

| ID | 需求 | 来源 |
|---|---|---|
| S01 | 把内容拖到菜单栏图标上，面板展开，显示各个槽；松手在哪个槽，就投递到哪里 | 用户 |
| S02 | 能拖的内容：选中的文字、网址、文件（PDF、图片、Markdown）、面板里的记录 | 用户 + 补充 |
| S03 | 投递时选择处理时间：立即、今晚、明早、自定义；默认立即 | 用户 |
| S04 | 槽由配置决定，例如「融入知识库」「存入全局记忆」「稍后读」，各有默认的处理方式 | 用户 + 补充 |
| S05 | 面板显示每个槽的待处理、已处理、失败数量；待处理记录可更改或取消投递，失败记录可手动重新投递 | 补充 |
| S06 | 已处理的条目能跳到处理结果（Facet 写回的笔记路径） | 补充 |

槽配置 `~/Library/Application Support/Clewline/slots.json`：

```json
[
  {"id": "knowledge", "name": "融入知识库"},
  {"id": "memory",    "name": "存入全局记忆"},
  {"id": "later",     "name": "稍后读", "defaultTime": "tonight"}
]
```

首次打开面板或选择投递时生成上面的配置。修改后重新打开即可加载。槽的 `defaultTime` 可用 `now`（缺省）、`tonight`（本地 20:00，已过则立即）、`tomorrow`（次日 09:00）。投递时也可以自选日期和时间。手动选过时间或更改已有投递时，切换槽保留原时间。

界面上称槽为「队列」。在速记浮窗按 `⇧⌘↩` 或从菜单栏面板进入投递选择，按住 `⌘` 并输入卡片编号选槽，左右键选时间，预览实际处理时间，按 `↩` 确认。按 `Esc` 返回编辑或列表。

单击槽查看本月和上月该槽的所有记录，未筛选时只显示最近 20 条。标题依次取决策结论、正文首行、引用首句、网页标题或附件名。仅未处理的记录可拖动。拖入文件时按真实路径复制到同名附件目录，原文件不移动。复制和记录写入在后台执行，出错保留待投递内容并提示。删除需确认，Markdown 记录进入废纸篓，保留附件和处理结果。取消投递保留原记录。

## 5. 数据：记录库（Clewline 与 Facet 的约定）

速记和拖进来的内容都是同一种东西：**一条记录，一个 Markdown 文件**。记录放在 Vault 下的 `records/`，它和 `artificial-intelligence/`、`computer-vision/` 平级，是一个独立的库，可以单独作为 Obsidian 库打开，随 Vault 的 Git 仓库同步到其他电脑。在 Facet 里，它是工作区中的「记录库」，也就是个人知识的证据层。投递只是给记录加两个字段，文件不移动。

```
~/Documents/Vault/records/2026/12/20261215-213000-some-article.md
~/Documents/Vault/records/2026/12/20261215-213000-some-article/   附件（可选）
```

```yaml
---
type: link                     # decision | idea | summary | quote | link | file，可空
created: 2026-12-15T21:30:00+08:00
source: Safari                 # 来源应用
url: https://…
title: …
# 决策类可选：options、conclusion、reason
review_at: 2026-12-22           # 可选，只写 YYYY-MM-DD，读取兼容旧时间戳
# 投递后才有：
slot: knowledge
process_at: 2026-12-16T09:00:00+08:00
# Facet 处理后写回：
processed_at: 2026-12-16T09:01:12+08:00
result: "[[artificial-intelligence/wiki/llm/某概念]]"  # 失败时改写 error
---
正文
```

- **Facet 怎么处理**：Facet 本来就索引整个 Vault。打开时和运行期间每隔一段时间，取一条有 `slot`、`process_at` 已到、还没有 `processed_at` 的最早记录，按 `slot` 处理，写回 `processed_at` 和 `result`（或 `error`），再取下一条。记录本身留在原处，作为证据层，Facet 产出的笔记链回它。
- **Clewline 怎么看状态**：用 FSEvents 监听 `records/`，读取本月和上月的记录，根据 frontmatter 判断状态，从正文补充标题，不建缓存。解析失败的文件单独提示。
- **多台电脑**：只在一台电脑的 Facet 上开启消化，否则两台会重复处理同一条。处理写回的字段集中在 frontmatter 末尾，减少 Git 合并冲突。
- **处理结果**：`result` 是产出笔记的 wikilink，使用相对 Vault 根目录的真实文件夹路径，不用库 ID，可带 `#标题`。
- **更改、取消投递**：只对没有 `processed_at` 的记录开放。更改时更新 `slot`、`process_at`，取消时同时删除这两个字段。
- **重新投递**：同时有 `processed_at` 和 `error` 的记录为失败，Facet 不自动重试。只有用户手动选择「重新投递…」时，Clewline 才重新读取文件，确认仍为失败后删除 `processed_at`、`error`、`result`，再写入新的 `slot` 和 `process_at`。成功处理的记录不能更改投递。

## 6. Skills 管理（M2）

### 6.1 本机现状和官方规则（2026-12-16）

只读统计发现 `~/.skills/` 下有 65 个含 `SKILL.md` 的目录。下表前三个目录接入同一批 18 个，另有 47 个未直接接入。`.skill-lock.json` 只有 53 条来源和安装记录，缺失项仍显示在矩阵中。

| Agent | 用户级 skills 目录 | 本机现状 |
|---|---|---|
| Claude Code | `~/.claude/skills/` | 18 个软链接，另有只读的 `synced/` |
| Codex | `~/.agents/skills/` | 18 个软链接，`~/.codex/skills/.system/` 单独列为只读 |
| Antigravity | `~/.gemini/config/skills/` | 18 个软链接 |
| OpenCode v2.5.1 | `~/.config/opencode/skills/` | 目录尚不存在，兼容目录里有 18 个不同的 Skill |

[Codex 官方文档](https://learn.chatgpt.com/docs/build-skills#where-codex-loads-local-skills)把 `$HOME/.agents/skills` 列为 USER 目录，明确支持软链接。Clewline 只向这个用户目录接入，不改系统内置 Skill。

[OpenCode 官方文档](https://opencode.ai/docs/skills/)说明，同 ID 的全局来源按 `~/.claude/skills`、`~/.agents/skills`、`~/.config/opencode/skills` 顺序加载，后者优先。矩阵的复选框只代表直接链接，兼容读取另标“自动共享”。关掉 OpenCode 自己的链接后，同 ID 的兼容项仍可被发现。矩阵不推断项目、插件、权限规则或当前会话实际加载结果。

要只对 OpenCode 排除一项，在 [全局配置](https://opencode.ai/docs/config/) `~/.config/opencode/opencode.json` 的 `permissions` 数组中追加如下规则。用目录对应的 Skill ID 替换 `example-skill`，放在宽泛的 allow 规则之后，最后匹配的规则生效。

```json
{"action": "skill", "resource": "example-skill", "effect": "deny"}
```

该规则会在模型列表中隐藏该 ID 并拒绝加载。Clewline 不写 OpenCode 配置。兼容目录判定由临时目录测试覆盖，真实会话的权限效果待用户验收。

### 6.2 需求

| ID | 需求 | 来源 |
|---|---|---|
| K01 | 矩阵视图：行是 `~/.skills` 里的 skill，列是各 Agent，格子是复选框，启用时在该 Agent 的目录里建软链接，停用时删软链接，成功后只更新对应格子 | 用户 |
| K02 | 每个 skill 显示 SKILL.md 里的 name 和 description，支持搜索和「全部 / 未启用 / 已启用」筛选，至少有一个直接链接即为已启用 | 补充 |
| K03 | 显示来源仓库和安装时间（读 `.skill-lock.json`）；来源文件或单项 SKILL.md 出错时提示并保留其余信息。安装、更新仍交给 skills CLI | 补充 |
| K04 | 只管理指向 `~/.skills` 的软链接；Agent 目录里的真实文件夹（如 Codex 的 `.system`、Claude 的 `synced/`）只显示，不动 | 补充 |
| K05 | 批量操作：在所有 Agent 中启用或停用一个 skill，或把某个 Agent 的配置复制给另一个 | 补充，可删 |

Agent 的默认目录和兼容来源集中在 `Agent.info`。独立设置窗可选择或输入 Vault 根目录、Skills 正本和四个 Agent 目录，存储时去掉首尾空白，不迁移旧数据。批量复制只同步可管理的直接链接。确认前列出将启用、停用和跳过的项数，确认后移除目标列多余链接，跳过未托管项。单项失败不影响后续操作，结束时列出未完成项。

## 7. 调用链路（M3，不急）

### 7.1 需求

| ID | 需求 | 来源 |
|---|---|---|
| R01 | 按工作区显示调用链路：主会话为根，下挂它调起的子会话，可多层。同时覆盖跨 Agent 委派（如 Claude 通过 `codex-worker` 调 Codex）和各家原生子代理 | 用户 |
| R02 | 链路关系只读获取，不要求 Agent 主动上报。原生子代理读各家存储里的父会话字段；跨 Agent 委派读 worker 的状态文件，历史会话从父会话记录里的 worker 调用反推，见 §7.3 | 补充 |
| R03 | 每个节点显示：Agent 图标、标题、状态（运行中 / 等待输入 / 空闲 / 已结束）、最近一条用户消息和回复的一行摘要、最后活动时间 | 用户 + 补充 |
| R04 | 实时更新：新会话、新子会话和状态变化在几秒内出现 | 补充 |
| R05 | 菜单栏面板第二页，按工作区分组，子会话缩进在父会话下并用连线标出调用方向，可折叠 | 用户 + 补充 |
| R06 | 点击一行：该会话正在某个终端或应用里打开时，激活那个窗口并切到对应的标签页 | 用户 |
| R07 | 会话没有打开时不跳转，行内标明「未运行」，提供复制 resume 命令 | 用户 + 补充 |
| R08 | 终端只支持 Ghostty，精确到标签页。Claude 桌面端、Antigravity 等桌面应用里的会话只激活应用 | 用户 |
| R09 | 每个节点可复制完整 session_id，或带工作目录的 resume 命令（如 `cd <dir> && codex resume <id>`） | 用户 |
| R10 | 右键「在终端中继续」：在 Ghostty 新标签页执行 resume（micod 已有实现） | 补充，可删 |
| R11 | 在 iPad、手机或另一台电脑上只读查看（以后）：先考虑本机只读网页，局域网或 Tailscale 访问 | 用户（之后做） |

### 7.2 不做

会话全文搜索、阅读页、在应用里发消息、删除和起名（micod 已做）；额度和用量显示；权限审批。

### 7.3 数据来源（M3 实测确认）

| 要拿到什么 | 来源 | 状态 |
|---|---|---|
| 会话列表、标题、工作目录、最近消息 | 各家原生存储，只读。四家解析器 micod 已实现，可搬过来裁剪 | 已有 |
| 原生子代理的父子关系 | Claude `subagents/`、Codex `parent_thread_id`、OpenCode `parent_id`、Antigravity `parent_conversation_id` | 已有（micod） |
| 跨 Agent 委派的父子关系（实时） | worker 启动子会话时写 `~/.local/state/<agent>-worker/<SESSION_ID>.json`，可在其中补记父 Agent 和父会话 ID。四家都把当前会话 ID 放进环境变量：Claude Code `CLAUDE_CODE_SESSION_ID`（已实测）、Codex `CODEX_THREAD_ID`、OpenCode `OPENCODE_SESSION_ID`、Antigravity `ANTIGRAVITY_CONVERSATION_ID`（后三个待实测） | 待定，见 §11 |
| 跨 Agent 委派的父子关系（历史） | 父会话记录中的 `*-worker` 工具调用，结果末行 `SESSION_ID=<id>` | 待实现 |
| Claude Code 的运行状态和进程 | `~/.claude/sessions/<pid>.json`：sessionId、cwd、status、entrypoint、hostSessionId | 已核实（2.1.346） |
| 其他三家的运行状态和进程 | 进程参数、打开的会话文件、记录文件最后写入时间 | 待实测 |
| 进程所在的终端标签 | worker 状态文件里的 Ghostty terminal id；非 worker 启动的会话走 pid → tty → Ghostty AppleScript | 部分已有 |

## 8. 参考项目

| 功能 | 项目 | 借鉴什么 |
|---|---|---|
| 速记 | [Drafts](https://docs.getdrafts.com/) | 先记下、后处理；未保存的草稿不会因为关窗丢失 |
| 速记 | Things 的 Quick Entry | 呼出时自动带上当前网页、选中文字 |
| 速记 | Raycast Notes、[Tot](https://tot.rocks/) | 一个快捷键开关的纯键盘浮窗；菜单栏常驻、内容有限不无限堆积 |
| 速记 | Apple 快速备忘录 | 重访同一网页时提示旧笔记，情境召回的思路（在 Facet 实现） |
| 速记 | flomo、[Saner.ai](https://www.saner.ai/) | 无压力的短记录；先随手倒出来，再由 AI 整理和召回 |
| 中转槽 | [Dropzone 4](https://apps.apple.com/app/id1485052491)、[Dropover](https://apps.apple.com/app/id1355679052) | 菜单栏面板里的动作网格；拖到菜单栏图标弹出暂存架 |
| Skills 管理 | [vercel-labs/skills](https://github.com/vercel-labs/skills)、[cc-switch](https://github.com/farion1231/cc-switch) | 一份正本、各 Agent 目录用软链接指过去；多个 Agent 的配置集中管理 |
| 链路展示 | [TriBody-Agents](https://github.com/AFangTeam/TriBody-Agents)、[agents-tree](https://github.com/blavka/agents-tree)、[agent-flow](https://github.com/patoles/agent-flow) | 派单 / 回执的表达、会话与嵌套子代理画成树、调用方向的连线 |
| 状态与跳转 | [agent-notch](https://github.com/realfishsam/agent-notch)、Vibe Island、[Open Island](https://github.com/Octane0411/open-vibe-island)、`~/Projects/Delegation`、[Agent Sessions](https://github.com/jazzyalex/agent-sessions) | 不装钩子的状态检测；按 tty / terminal id 切到 Ghostty 标签页；复制 resume 命令 |

## 9. 技术方向

- Swift 6、SwiftUI + AppKit、SwiftPM，菜单栏应用（`NSStatusItem` 接收拖放，`NSPanel` 做速记浮窗），与 micod、Facet 一致；复用 micod 的只读解析、Ghostty 脚本和 Agent 图标。
- 不常驻后台服务，不开端口。记录是文件，Skills 是软链接，链路靠只读各家存储。
- 命名：App `Clewline.app`，命令行 `clewline`，Swift target 前缀 `Clewline`。clew 是阿里阿德涅的线团，顺着它能走回迷宫入口：记下的东西顺着线能找回来，line 也是调用链和应用之间的连线。

## 10. 里程碑（草案）

| 阶段 | 内容 | 验收 |
|---|---|---|
| M1 速记与中转槽 | 速记浮窗、记录写入、菜单栏面板（最近记录、各槽状态）、拖放投递、处理时间、撤回 | 一个快捷键记下一条决策，5 秒内回到原来的工作；从 Safari 拖一个网址到「融入知识库」、选「今晚」，到点后 Facet 处理，面板显示已处理并能跳到产出的笔记 |
| M2 Skills 管理 | 管理窗、矩阵视图、软链接开关、来源信息；OpenCode 兼容目录实测 | 把一个未接入的 skill 只接给 Codex，Codex 新会话能用，Claude Code 看不到，OpenCode 显示兼容来源 |
| M3 调用链路 | 四家会话与 Ghostty 标签定位、链路树、状态、跳转、复制 session_id 与 resume 命令 | Claude 通过 `codex-worker` 派活时，面板里实时出现 Claude → Codex 的链路，点击能切到对应标签页 |
| 以后 | 手机端速记；多端只读查看 | 按需排期 |

M1 的投递处理依赖 Facet（Facet PLAN 的 M06），两边按 §5 的约定各自开发。

## 11. 已确认与待定

已确认（2026-12-15）：
- 速记应用并入 Clewline；三层入口：速记浮窗、菜单栏面板、管理窗。
- Clewline 只管记下、送出、看近期；检索与召回在 Facet。
- 记录放在 `~/Documents/Vault/records/`，独立成库，Obsidian 里可见；投递只加字段，文件不移动。
- 终端只做 Ghostty；不要会话阅读和搜索。

待定：
- 跨 Agent 委派的父子关系怎么拿（M3）。方案 A：worker 启动子会话时把父会话 ID 写进状态文件（读 §7.3 的环境变量，worker 改几行），子会话一启动就能准确挂到父会话下。方案 B：不改 worker，只读父会话记录；子会话运行期间只能按「同一工作目录、时间相近」猜，同目录并行委派时会挂错。
