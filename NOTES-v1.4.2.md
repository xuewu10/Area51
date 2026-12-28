# NOTES v1.4.2 (build 17) — Duo 真适配（SDK）+ 镜片按钮防抖

日期：2026-12-26。触发：build 16 真机验证 — 用户确认装的是 1.4.1 (16)，
Duo 展开仍无适配；另报眼镜端按钮一直抖、无法选择。

## 1. Duo 没适配的真因：构建 SDK，不是布局代码

苹果按**构建用的 SDK**决定 App 在 Duo 内屏上拿到的画布（多家开发者
资料与苹果 Group Lab 纪要一致）：

- iOS 26 SDK（Xcode 26）构建 → 内屏居中手机窗 + 黑边，且不响应折叠
- iOS 27 SDK → 可缩放、近全屏
- iOS 27.1 SDK（Xcode 27.1）→ 铺满内屏

build 15/16 都是 CI 的 macos-26 镜像构建（Xcode 26.6，
DTSDKName=iphoneos26.5），所以 App 根本没拿到展开后的尺寸 —
尺寸类别（15）和宽度判断（16）两种写法都无从触发。内屏尺寸：
竖拿 669×951 pt、横拿 951×669 pt，外屏 466×678 pt；build 16 的
宽度判断（≥500 → 5 列）在真画布下是对的，保留。

修复：CI 改用 GitHub 的 **xcode-27** 镜像（默认 Xcode 27.1，
/Applications/Xcode_27.1.app），workflow 里 runs-on 改 xcode-27、
xcode-select 钉死 27.1。注意 iOS 27 SDK 要求 UIScene 生命周期 —
本 App 的 Info.plist 已有 UIApplicationSceneManifest，SwiftUI
@main 亦为 scene 模型，应无碍；以 CI 结果为准。

另加诊断：手机端「版本」区新增一行**窗口宽度（pt）**，真机一眼
可验：外屏应约 466、内屏竖拿约 669、横拿约 951；若仍显示 466
上下就是画布还没拿到。

## 2. 镜片按钮抖动

GlassesModel 渲染循环旧逻辑：飞行中**无条件**每 200 ms（5 Hz 设置）
整屏重发，ButtonGroup 也在屏内 — 按钮每秒被重建 5 次，必然抖、
选不中。地面时数值键变化也会整屏重发。

修复：去掉 `snapshot.isFlying ||` 无条件重发；screenKey 删除恒定
的 "flying" 键，三屏一律按**显示值**做键 — 显示内容没变就不发。
飞行中升降率等数值真变化时仍会发（数据新鲜度不变），静止时零重发。

## 版本与验证

- project.yml 四处 → 1.4.2 / 17。
- 真机验证清单：Duo 展开 Vario 铺满内屏、瓷砖 5 列、窗口宽度行
  显示约 669/951；折叠回外屏 3 列、约 466；14 Pro Max 无变化；
  眼镜端三屏按钮静止时不抖、可选中；飞行中数值照常刷新。
- 配色（彩色版）未进本版：等用户看完空间预览点头后进 build 18。

## 构建结果（2026-12-26）

- 本地提交 16e3565；GitHub 网页端四笔提交：edfc7fb（build.yml）、
  ad9e10d（GlassesModel）、52ec60f（ContentView）、ca73f27（project.yml）。
- Actions run 32 成功（run 51970180110）。产物 dist/build17-artifact.zip；
  IPA 已验：**1.4.2 (17)，DTSDKName = iphoneos27.1**（Xcode 27.1 构建，
  Duo 全画布的决定性条件已满足），4,374,579 字节 →
  dist/LynxVario-v1.4.2-build17.ipa，2026-12-26 已发用户，待真机验证。
