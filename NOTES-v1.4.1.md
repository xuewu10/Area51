# NOTES v1.4.1 (build 16) — Duo 展开适配修复

日期：2026-12-26。触发：build 15 真机验证（iPhone Duo）— 展开后仪表盘
瓷砖仍是 3 列，适配未生效，用户反馈"展开后没有适配"。

## 根因

v1.4.0 的列数切换用 `@Environment(\.horizontalSizeClass)`：
compact → 3 列、regular → 5 列。真机证实 **Duo 展开竖屏时系统仍报
.compact**，regular 分支永不触发（ADAPTATION-v1.4.0.md 文末验证清单
里预先标注的正是这个风险）。

## 修复（仅 Sources/ContentView.swift + project.yml 版本号）

- 删除 horizontalSizeClass 依赖，改为按**实际视图宽度**判断：
  新增 `dashboardColumns(for width:)`，宽度 ≥ 500 pt → 5 列，
  否则 3 列。现有 iPhone 竖屏宽度 ≤ 440 pt，Duo 展开远宽于此，
  500 pt 阈值两侧都安全。
- body 里在 List 外包一层 `GeometryReader`，把 `proxy.size.width`
  传给 LazyVGrid。折叠↔展开时宽度实时变化，列数随之切换。
- 大数字防截断（lineLimit + minimumScaleFactor）不变；
  飞行/vario/音频/镜片端代码零改动。
- 版本：project.yml 四处 1.4.0/15 → 1.4.1/16。

静态复核：括号配平（{} 100/100、() 234/234）；本环境无 Xcode，
以 GitHub Actions CI 构建为准。

## 构建结果（2026-12-26）

- 本地提交 9b6aa06；GitHub 网页端两笔提交 14ca893（ContentView.swift）、
  594f41c（project.yml）——内容与本地一致，老规矩：SSH 通了之后先把
  本地 main 对齐 origin 再推。
- Actions run 28 成功（run 51967910029）。产物 dist/build16-artifact.zip；
  IPA 已验：Lynx Vario / com.area51.lynxvario / **1.4.1 (16)** /
  MinOS 17.2，4,369,476 字节 → dist/LynxVario-v1.4.1-build16.ipa，
  2026-12-26 已发用户，待真机验证（清单见上）。

## 真机验证清单（装 build 16 后）

- [ ] Duo 展开：统计瓷砖变 5 列
- [ ] Duo 折叠：瓷砖 3 列、大数字不截断
- [ ] 飞行中折叠↔展开切换：列数实时切换、List/sheet 不错乱
- [ ] iPhone 14 Pro Max：与 v1.3.0 一致（宽度 < 500，恒 3 列）
- [ ] 版本行显示 v1.4.1 (build 16)
