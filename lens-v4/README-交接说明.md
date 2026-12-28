# Lynx Vario · Lens V4 — 电蓝光晕版
## 供另一个 Dot 接手 iOS 集成

**V4 独立设计原型。** 这是可运行的独立眼镜端设计原型、不是已编译的 iOS App、也不是 Meta 官方 Mock Device Kit 运行产物。不要把它当作可用于飞行的导航仪。

### 1. 先运行确认布局

解压后直接用桌面浏览器打开 index.html（无需 npm、无需网络或账号）；也可在解压目录执行 python3 -m http.server 8000 后访问 http://localhost:8000。

- 设备画面逻辑尺寸 **600 × 600**，自适应浏览器。
- 向左或右滑动、或键盘左右键切换三页，无切屏按钮、无页码圆点。
- 第一页轻触曲线或按 Enter 切换升降率／高度历史，算同一页。
- 第三页镜片外的朝向滑杆或 A/D 键模拟眼镜头部转动；这只是测试控制，不能出现在最终眼镜画面里。
- reference/HUD-V4-browser-preview.jpg 是实际运行的浏览器截图，**不是** 官方 Meta 模拟器截图。

### 2. 不要改动已经确认的视觉布局
- 第一页仪表：主升降率大字，白色字芯、电蓝色描边与蓝色外光晕；上升绿色箭头。高度/AGL、曲线、地速和滑翔比分层排列。蓝牙、电池使用图标及数字，不写标签。
- 第二页：两列数据卡（风速/风向、空速估算、飞行距离、到降落点、最大上升、最大下沉）；底部飞行时长和 GPS 精度。电蓝主色、语义色卡片边框。
- 第三页：大面积矢量底图（**不要卫星图**），固定左上角升降率、ALT、AGL，上方朝向，底部速度及降落点距离，小字号读数叠加；当前飞行位置保持居中，飞行轨迹/道路随头部朝向旋转，读数保持不动。图标、箭头、线段可使用高对比色。
- V4 白芯 + 电蓝描边（#2584ff）+ 双层外光晕，保留绿色爬升、红色下沉、金色轨迹的语义提示。不要把界面变得难读。手机端保持原 Build 19 设计不动。最终眼镜语言跟随手机设置（中文/English）。

### 3. 数据来源和接口分工
**手机：** 实时读取 GPS、气压、速度、飞行时长、起飞点、IGC 轨迹等。以当前真实 GPS 位置选择附近矢量底图，实时更新当前位置与轨迹，而不是持续显示样例地图。飞行前按区域预下载和验证地图缓存；联网可更新缓存，但飞行过程应可以完全离线。原项目的空速为估算值，必须标识。

**眼镜：** 使用 MWDATMotion（需要 Developer Center 对该应用开启实验功能）读取眼镜 IMU；优先用有效的融合姿态/磁力计得到眼镜朝向，结合陀螺仪短时转动、重力倾斜修正，处理磁偏角、角度跨 0/360°、时间戳和失效。禁止用手机陀螺仪冒充眼镜朝向。若未开启或传感器不可用，按清晰标注的既有 GPS 航向或正北兜底，不伪造数据。用 MWDATInputs 处理真实眼镜滑动（实验功能同样需开启）；不要恢复底部切屏按钮。

原型中的 window.setLynxHeadHeading(degrees) 是显示层输入示例，0° 为北，90° 为东，地图随 heading 的反向增量绕当前位置旋转。window.setLynxFlightPosition(lat, lon) 是样例区域 GPS 平移接口；它不是完整的生产地图数据源。生产集成必须动态替换区域、轨迹和每项读数，不能复制硬编码演示值。 示例地图中心 45.610/-63.5564（Wentworth）仅用于验收，并非用户的实时位置。

Meta/Ray-Ban 官方说明其自带地图数据来自 Overture 与 OpenStreetMap。不应假设第三方 DAT App 可以直接访问自带地图组件。采用合法可预下载的 OSM/Overture 兼容矢量数据；地图渲染与数据更新分离。Google Maps API 需独立凭据、计费及联网，不符合默认离线要求，未经用户另行同意不要接付费 API。示例 data/wentworth-vectors.json 保存本地投影后的实际 OSM 矢量数据。生产应下载带地理坐标的区域数据，并按实时位置投影，不直接将此样例坐标作为全国底图。地图数据需遵守 ODbL 1.0，保留 © OpenStreetMap contributors 归属。
参考：https://www.openstreetmap.org/copyright
原始样例查询：https://api.openstreetmap.org/api/0.6/map?bbox=-63.593,45.585,-63.520,45.635

### 4. 还没有完成的 native 集成
以 LynxVario-v1.5.1-build19-source.zip / LynxVario-build19-preview-import.zip 为原工程依据，保留 XcodeGen、手机布局、离线逻辑、声音及已有飞行录制功能。不要把这个 HTML 当作 Swift 代码直接编译。

1. 在 Xcode 27.1 / iOS Simulator 中运行现有 LynxVarioPreview 目标，排查 MWDATMockDevice 配对和 SDK configure 生命周期。先使用官方 DisplayAccess 样例确认 MockDeviceKit 能工作，再让生产 GlassesModel 送入 demo snapshot。保持 mock 代码与正式 target 隔离。
2. Native MWDATDisplay 文本有平台样式限制；颜色、描边、辉光不能假设能用原生 Text 任意设置。可研究以 UIKit/CoreGraphics 或本地 Web/SVG 渲染成 600×600 图像，再用已验证的 DAT 本地图像能力发送；先验证 SDK 所用版本及图像大小、频率与输入支持。避免每次重发相同画面。若转向更新仍慢，应采用缓存并优化重绘节流，不可用录制视频假装实时。
3. 使用电话 GPS 和眼镜 MWDATMotion 的独立数据源，以本地矢量投影渲染动态地图。处理缺失或过期数据、离线地图区域边界、地图方向、GPS 信号和蓝牙/电池真实状态。
4. 验收：必须拿到官方 Mock Device Kit 的三张 600×600 真实渲染截图。第一页高度历史状态可另附，不是第四个页面。确认左右滑、曲线切换、头转向、地图动态位置、弱网/离线、传感器缺失的表现。保留手机端原布局。之后才构建新的 IPA。真实飞行前必须在地面及安全环境和真实设备进行校验；浏览器的示例数据不代表传感器正确。
5. 当前实测：普通 Chrome 中三屏键盘切换和曲线切换通过；地图头部模拟从 045° 到 060° 时真实 OSM 矢量底图逆时针转 15°、读数固定；V4 电蓝描边和光晕实际可见。云浏览器不支持安装 Meta Chrome Simulator 扩展，原生 Mock/iOS 未验收。不要宣称已通过官方模拟器。

官方参考：
- https://github.com/meta/meta-wearables-dat-ios/tree/main/samples/DisplayAccess
- https://github.com/meta/meta-wearables-dat-ios
- https://github.com/meta/meta-wearables-dat-ios/discussions/117 （Motion IMU 实验能力）
- https://chromewebstore.google.com/detail/meta-ray-ban-display-simu/jpjlmmodokemlepklkdbimceggpbjcll
- https://www.ray-ban.com/usa/c/frequently-asked-questions-meta-ray-ban-display （自带地图数据来源）
