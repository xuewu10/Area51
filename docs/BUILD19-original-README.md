# VarioValidation — DAT 最小验证 App

验证 Meta DAT 通道能否支撑飞行仪表（滑翔伞 vario）：

1. **连通性**：手机 App 经 DAT 本地链路（蓝牙/Wi-Fi，Meta AI App 管理）连接 Ray-Ban Display，建立 Display 会话。
2. **刷新率**：以 1/2/5/10/20 Hz 向镜片发送数字，记录每次 `display.send` 耗时（平均/p95/最大、成功/失败、实际达成帧率）。
3. **手环回传**：镜片上的 Stop 按钮用 Neural Band 捏合触发，验证点击回调回到手机 App。
4. **声音**：880 Hz 单音 + vario 升降音演示，经蓝牙音频路由到眼镜喇叭。
5. **传感器**：手机气压计升降率 + GPS 速度/高度读数（后续融合的基础）。

## 构建

无 Mac 时走 GitHub Actions 云编译：

1. 把本目录推到 GitHub 私有仓库。
2. Actions 自动跑 `build.yml`：XcodeGen 生成工程 → 模拟器编译检查（验证代码与 DAT SDK 1.0 接口对齐）。
3. 真机安装需要签名，二选一：
   - 免费：AltStore/SideStore 自签（7 天过期需重签）。
   - 付费：Apple Developer Program（CA$118.99/年）→ TestFlight 安装，最省事。

## 真机运行步骤

### 装机（免费签名，店里 Windows 笔记本配对一次）

1. 笔记本装 iTunes 和 iCloud（苹果官网下载版，不要微软商店版），再装 AltServer（altstore.io 下载）。
2. iPhone 用数据线连笔记本，手机上点「信任」。
3. AltServer 托盘图标 → Install AltStore → 选你的 iPhone → 输入 Apple ID 和密码（本人输入）。
4. 手机上：设置 → 通用 → VPN 与设备管理 → 信任开发者证书。
5. 打开 AltStore → My Apps → 右上角 + → 选 VarioValidation-unsigned.ipa → 安装。
6. 每 7 天续签：手机与笔记本连同一 Wi-Fi 时 AltStore 自动续签，或打开 AltStore 点 Refresh All。

1. 手机装好 Meta AI App，眼镜已配对，开发者模式已开（设置 → 眼镜 → 开发者模式）。
2. 打开 VarioTest → 点「连接眼镜（注册）」→ 跳转 Meta AI App 批准 → 返回。
3. 允许蓝牙、本地网络、定位（始终）、运动权限。
4. 点「建立镜片会话」→ 镜片出现 VARIO TEST 画面即连通。
5. 点「开始刷新率测试」，看镜片数字滚动；结束后手机上看每档结果。
6. 点「启动传感器」→「开始实时模式」，镜片显示升降率/高度/速度；捏合手环点 Stop 验证回传。
7. 声音测试：确认输出设备是眼镜，听单音与 vario 演示。

若报 `DAT_APP_ON_THE_GLASSES_UPDATE_REQUIRED`：在 Meta AI App 的 App Connections 里更新眼镜 DAT 程序，或点 App 内的「更新眼镜 DAT 程序」按钮后重试。

## 说明

- DAT 连接不经互联网、不经任何网址/服务器：手机与眼镜之间的本地链路。飞行时无信号可用。
- Info.plist 中 MetaAppID/ClientToken 为开发者模式占位值（0 / developer-mode-placeholder），自用测试无需 Wearables Developer Center 凭证。
- 工程由 XcodeGen 生成（project.yml），DAT SDK 经 Swift Package Manager 引入（facebook/meta-wearables-dat-ios 1.0.0）。
