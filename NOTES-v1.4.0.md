# Lynx Vario v1.4.0 (build 15) — iPhone Duo 自适应布局

2026-12-18。目标：同一个包在 iPhone 14 Pro Max 与折叠屏 iPhone Duo
（折叠/展开两种形态）上都能正常显示，不改飞行/vario/音频/记录逻辑。
详细审计与改动清单见 ADAPTATION-v1.4.0.md。

## 改动（仅 ContentView.swift 手机界面）
- 仪表盘大数字（升降率 64pt / 气压高度 44pt）加 lineLimit(1) +
  minimumScaleFactor(0.5)：窄屏（Duo 折叠）时数字等比缩小，不再截断/挤压。
- 九宫格统计瓷砖由写死 3 列改为按 horizontalSizeClass 自适应：
  compact（14 Pro Max、Duo 折叠）仍 3 列，与 v1.3.0 完全一致；
  regular（Duo 展开）5 列，瓷砖保持接近原来的尺寸，不被拉宽。
- 版本号在 UI 已有显示（「版本」行读 Bundle 版本），自动变为
  v1.4.0 (build 15)，无需新增界面。

## 没动
- 镜片端渲染尺寸（LensMap 地图 560×400、GlassesModel 曲线图 560×110）
  是给 600×600 镜片的，不是手机屏幕尺寸，行为不变。
- 方向仍锁定竖屏（飞行口袋使用场景的设计决定）；Duo 展开按竖屏
  宽屏处理。

## 版本号
project.yml 四处同步 1.4.0 / build 15（CFBundleShortVersionString、
CFBundleVersion、MARKETING_VERSION、CURRENT_PROJECT_VERSION；
Info.plist 走变量自动跟随）。

## 状态
✅ 2026-12-26 已云端编译出包：本机 SSH 直连被权限挡住，改走 GitHub 网页
上传两个文件（ContentView.swift、project.yml）触发 Actions，run 26 成功
（commit 296c621）。产物 dist/LynxVario-v1.4.0-build15.ipa 已验包：
版本 1.4.0 / build 15 / bundle id com.area51.lynxvario 无误。
⚠️ 注意：origin/main 上是网页上传的两个同名提交，本地 main 是内容相同
的一个本地提交，SSH 恢复后需先对齐（以 origin 为准）再推送。
剩余：真机验证未做 — 14 Pro Max 与 Duo（折叠+展开+飞行中折叠/展开
切换）各验一遍才算完成。安装走 SideStore（用户 2026-12-26 选定路线，
iOS 27 全程手机端），装好后导入此 IPA。
