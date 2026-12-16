# AGENTS.md — Clewline 开发约定

## 1. 项目目标与执行权限

Clewline 是 macOS 菜单栏小工具，面向本机单用户，主要应对 ADHD 的注意力分散和遗忘：速记、中转槽（把内容投递给 Facet 按时处理）、Skills 管理、Agent 调用链路。需求、范围和里程碑以 `Docs/PLAN.md` 为准。技术栈为 Swift 6、AppKit + SwiftUI、SwiftPM；不常驻后台服务，不开端口。外观与交互按 `~/.agents/guides/app-design.md`：原生、轻、像苹果官方应用。这部分要做好，但功能和数据正确优先，不在外观上反复返工。

**功能优先，简单实现，直接开发。它是一个顺手的小工具，不是平台。**

- 用户明确要求开始实现某个阶段或功能，即视为授权该范围的开发，不必再问。
- 常规实现细节自行决定。产品行为、功能范围或重大技术选型变化时，才向用户确认。
- 推送、发布和其他破坏性操作须经用户明确授权。

## 2. 文档与参考

- 优先级：用户最新的明确要求 > `Docs/PLAN.md` > 本文件。
- 记录库格式（PLAN §5）与 Facet 共用。改格式时同步改 `~/Projects/Facet/Docs/PLAN.md` 的 M06 和 Facet 的 `AGENTS.md` §3。
- 优先复用 `~/Projects/micod` 的现成代码：SwiftPM 结构、`Scripts/bundle.sh`、四家 Agent 会话的只读解析器、Ghostty AppleScript、Agent 图标。项目自用，不考虑许可证。

## 3. 用户数据的读写边界

- 产品行为上：Vault（`~/Documents/Vault`）里只写 `records/`；Skills 管理只在各 Agent 的 skills 目录里建、删指向 `~/.skills` 的软链接，不动 `~/.skills` 本身和目录里的真实文件夹；Agent 会话存储只读。
- 开发和测试不碰这些真实位置：记录库路径和各 Agent 目录都可配置，测试用临时目录或 `App/Tests/**/Fixtures/`。真实环境由用户验收。

## 4. 实现原则

- 选最直接的实现。能用普通的 struct、enum、函数和原生 API 解决的，不加抽象层、协议层或自制框架。
- 文件是唯一真相：记录是 Markdown 文件，状态在 frontmatter 里，Skills 是软链接本身；不另建数据库或缓存。
- 认真处理正常、失败、取消几条实际路径。不堆 fallback 和 retry，不静默吞掉错误。
- 不为虚构场景（多用户、云同步、跨平台）预先搭基础设施，不新建与任务无关的规划文档。

## 5. 依赖

Apple 原生 API 优先。确需新增依赖时先说明原因，用 `exact:` 固定版本。

## 6. 验证

- 纯文档修改不编译。代码修改用现有构建命令做一次编译检查。
- 本机只有 Command Line Tools：默认的 27.2 SDK 加载不了 SwiftUI 宏，构建和测试都指定 26.5 SDK；测试还要关掉沙盒并显式加载 Testing 宏插件。本项目命令：编译 `swift build --package-path App --sdk /Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk`；测试 `swift test --package-path App --disable-sandbox --sdk /Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk -Xswiftc -load-plugin-library -Xswiftc /Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing/libTestingMacros.dylib`；打包 `Scripts/bundle.sh`。手动开发验收时可用 `CLEWLINE_HOME` 指向临时主目录，隔离 Vault、Skills 和槽配置。
- 只为核心规则补测试：记录文件的读写与 frontmatter、处理时间（今晚、明早）的计算、记录状态判定、Skills 矩阵的软链接判定与开关、调用链路的父子关系解析。用 fixture，不为样式或简单模型写测试。
- 不写冒烟测试、临时验证脚本或覆盖率工程。不篡改测试，不放宽断言，不声称未执行的测试已通过。

## 7. 交付

完成并通过必要检查后，创建本地 Git 提交，提交说明用中文，只纳入本次更新的文件；用户明确要求暂不提交时照办。交付时简短说明：完成了什么、关键改动文件、实际做过的检查、提交哈希、仍然存在的限制（包括待用户实测的项）。

**判断标准：用户用起来是否更顺手、更少分心，功能是否按计划工作，代码是否足够简单。**
