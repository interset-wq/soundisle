# 文档索引

| 文档                                                   | 内容                                             | 适用平台            |
| ------------------------------------------------------ | ------------------------------------------------ | ------------------- |
| [`roadmap.md`](roadmap.md)                             | 当前状态、下一步、待评估候选与明确不做           | 全部                |
| [`changelog.md`](changelog.md)                         | 历史发布记录与功能/修复索引                      | 全部                |
| [`agent-cli.md`](agent-cli.md)                         | 发现文件、CLI、MCP server 与 agent skill         | 桌面端              |
| [`update-mirrors.md`](update-mirrors.md)               | 更新线路表 `mirrors.json` 的结构、安全约束与验证 | 全部                |
| [`windows-verification.md`](windows-verification.md)   | Windows 构建、冒烟清单、已验证记录与排障         | Windows             |
| [`android-verification.md`](android-verification.md)   | Android 安装、验收清单与真机验收记录             | Android             |
| [`testing-guide.md`](testing-guide.md)                 | Android 冒烟、分模块用例、排障决策树与日志采集   | Android             |
| [`signing.md`](signing.md)                             | Android 稳定 release 签名与 CI secrets           | Android             |
| `feedback/`（本地，不提交 git）                        | 本机验收反馈与问题记录                           | 本地                |

## 维护约定

- **计划与历史分开**：`roadmap.md` 只写还没做的事；完成后把条目写进 `changelog.md`，
  并从路线图移除，避免两处同时累积。
- **不按版本复制手册**：`testing-guide.md` 只保留当前有效的用例；每版改了什么写在
  `changelog.md`，不再新增「x.y.z 重点回归」章节。
- **平台不混写**：Windows、Android 的验收步骤分别放在对应文件；Linux 暂停期间只在
  路线图里标注状态，不新增长篇指南。
- **版本号单一来源**：`app/pubspec.yaml` 的 `version`，文档里引用前先核对。
