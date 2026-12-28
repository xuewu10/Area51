# ADAPTATION v1.4.0 — iPhone 14 Pro Max + iPhone Duo（折叠/展开）适配

日期：2026-12-18。范围：Lynx Vario 手机端 SwiftUI 界面（Sources/ContentView.swift）。
飞行/vario 逻辑、音频、记录器、镜片端行为一律未动。

## ⚠️ 编译状态

**本版未编译。** 本环境没有 Xcode，所有改动只做了逐行静态复核
（Swift 语法、SwiftUI 修饰符链、属性包装器对成员初始化器的影响）。
在 Mac 上构建并在两台真机上实测通过之前，本版不算完成（见文末清单）。

## 审计结果：写死/有风险的地方

| 位置 | 内容 | 判断 |
|---|---|---|
| ContentView.swift 大数字行 | 升降率 `.system(size: 64)`、气压高度 `.system(size: 44)`，HStack 并排，无 lineLimit / minimumScaleFactor | **有风险**：Duo 折叠窄屏时 Text 不会自动缩小，可能截断或挤压同行布局 |
| ContentView.swift 统计瓷砖 | `LazyVGrid` 写死 3 个 `.flexible()` 列 | **有风险**：Duo 展开（约平板宽）时 3 列瓷砖被拉得很宽，难看且浪费宽度 |
| ContentView.swift 状态点 | `.frame(width: 12, height: 12)` 圆点 | 无风险：固定小装饰，任意宽度成立 |
| ContentView.swift 曲线图 | `.frame(height: 64)`，Canvas 按实际 size 绘制 | 无风险：只定高、宽自适应 |
| ContentView.swift 状态 chips | 3 个 TagChip 的 HStack（caption2 短标签） | 低风险：总宽约 260pt，任何手机宽度都放得下，未改 |
| ContentView.swift 其余 | List / NavigationStack / Slider / Picker / Toggle / sheet(.medium detent) | 全部流式布局，天然随宽度变化，未改 |
| GlassesModel.swift:712 | 曲线图渲染图 560×110 | **镜片端**（600×600 镜片用图），不是手机屏幕尺寸，按要求未动 |
| LensMap.swift:27 | 地图快照 560×400 及全部 overlay 坐标 | **镜片端**渲染，按要求未动 |
| VarioModel / FlightRecorder / VarioAudio / VarioSettings | 无任何 View | 无界面代码，未动 |
| project.yml / Info.plist | 竖屏锁定（UIInterfaceOrientationPortrait）、单 Scene | 故意保留：飞行口袋场景的设计决定；Duo 展开按竖屏宽屏用。列为已知取舍 |

## 改动（仅 2 处，均在 ContentView.swift）

1. **大数字防截断**：升降率与气压高度两个大字 Text 各加
   `.lineLimit(1)` + `.minimumScaleFactor(0.5)`。
   窄屏时数字等比缩小而不是被截断；在 14 Pro Max 上像素级无变化。
2. **瓷砖列数自适应**：新增
   `@Environment(\.horizontalSizeClass) private var horizontalSizeClass`
   与计算属性 `dashboardColumns`：compact → 3 列（与 v1.3.0 一致），
   regular → 5 列；LazyVGrid 改用该属性。
   （@Environment 属性有默认值，不改变 ContentView 的成员初始化器，
   LynxVarioApp 的构造调用不受影响。）

版本号：project.yml 四处 1.3.0/14 → 1.4.0/15；UI「版本」行读
Bundle 版本，自动显示 v1.4.0 (build 15)，原已存在，未新增界面。

## 仍需真机验证（Mac 构建后）

- [ ] Mac/Xcode 构建通过（本环境无法编译）
- [ ] iPhone 14 Pro Max：界面与 v1.3.0 逐屏对比，无变化
- [ ] iPhone Duo 折叠态：大数字不截断、瓷砖 3 列、连接卡片 chips 不溢出
- [ ] iPhone Duo 展开态：瓷砖变 5 列（取决于系统给展开竖屏的
      horizontalSizeClass 是否为 .regular——若仍是 .compact，
      瓷砖保持 3 列宽版，能用但宽，需回看是否改按宽度判断）
- [ ] 飞行中折叠↔展开切换：List 滚动位置、曲线图、sheet 不错乱
- [ ] 镜片三屏显示与 v1.3.0 完全一致（镜片端零改动，抽查即可）
