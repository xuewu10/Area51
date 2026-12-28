# Lynx Vario v1.2.2 (build 13) — 修复：注册失效死路（重置眼镜连接）

## 问题（2026-12-07 真机复现）

用户重装 Vario（v1.2.1 build 12）后打开 App：

- 「眼镜」栏显示 **注册：已注册**
- 但 **设备：No device、可用设备：无**
- 「建立镜片会话」按钮灰色点不了（`.disabled(!deviceReady)`，无设备即不 ready）
- 眼镜蓝牙音频通道正常（声音栏输出设备显示 Meta RB Display 0051），即眼镜与手机的蓝牙链路没问题
- 但 DAT 的 `devicesStream` 始终为空，Meta AI 前台停留、重启 App、重启眼镜均无变化

## 根因判断

SDK 报告的注册状态是旧的/失效的缓存注册：`registrationState == .registered`，但该注册已不能让 SDK 发现任何设备。而我们的代码里：

- `register()` 在 `state == .registered` 时直接 return（防重复注册的 guard）；
- UI 只在未注册时才显示「连接眼镜（注册）」按钮；
- 全程序没有任何注销/重置路径。

三者叠加 = 注册一旦失效，用户无路可走（按钮灰、没设备、不能重注册）。

## SDK API 核实（2026-12-07，克隆官方仓库 facebook/meta-wearables-dat-ios 查证）

注销 API **真实存在**，不是猜的：

- `Wearables.shared.startUnregistration()` — `async throws`，抛 `UnregistrationError`（`.alreadyUnregistered` / `.configurationInvalid` / `.metaAINotInstalled` / `.unknown`）。
- 出处：官方仓库 `plugins/mwdat-ios/skills/permissions-registration/SKILL.md`「Unregister」一节；`AGENTS.md` 第 882、915、1156 行；官方示例 DisplayAccess 的 `WearablesViewModel.disconnectGlasses()` 用的就是 `try await wearables.startUnregistration()`。
- 注销与注册一样经 Meta AI App 完成、经深链回调返回；App 入口已有的 `handleUrl` 转发同时覆盖 `.unregistrationError`，无需新增回调处理。
- 对照：`startRegistration()` 抛 `RegistrationError`，含 `.alreadyRegistered` —— 也印证了已注册状态下重复注册会被 SDK 拒绝，原 guard 逻辑没错，缺的是注销出口。

## 修法（v1.2.2 build 13）

1. `Sources/GlassesModel.swift` 新增 `resetConnection()`：
   - 防重入（`resetTask`）；先 `teardownSession()` 清掉本地会话、`manualDisconnect = false`；
   - `try await wearables.startUnregistration()`（错误先存下，含无害的 `.alreadyUnregistered`）；
   - 轮询 `registrationState`（由既有 `registrationStateStream` 观察保持最新），等它离开 `.registered`，最长约 30 秒活跃时间（用户在 Meta AI 里操作时任务挂起，回来继续）；
   - 若仍为 `.registered`：把注销错误（或中文提示）报到 `errorMessage` 并中止，不硬调注册；
   - 状态已清且不在 `.registering` 时，`try await wearables.startRegistration()` 重新注册；注册成功后既有 `autoConnectIfPossible()` 会在设备出现时自动建会话。
2. `Sources/GlassesModel.swift` 新增 `noDeviceWarning`：已注册且 `deviceSummary == "No device"` 持续 ≥10 秒时置真（`refreshDeviceState()` 里更新，2 秒轮询驱动），设备出现或注销后自动清除。
3. `Sources/ContentView.swift`「眼镜」Section：
   - 无论状态如何，始终显示「重置眼镜连接（重新注册）」按钮（普通样式，与红色 destructive 的「退出镜片会话」区分；重置进行中禁用）；
   - `noDeviceWarning` 为真时显示提示行：「已注册但没发现眼镜，可以点上面的重置按钮重新注册。」
4. `project.yml`：版本 1.2.1 (12) → **1.2.2 (13)**（CFBundleShortVersionString / CFBundleVersion / MARKETING_VERSION / CURRENT_PROJECT_VERSION 四处同步）。App 界面版本号读 Bundle，无需改硬编码。

## 验证状态

- 代码已提交推送、CI 构建待父代理走浏览器路线确认并下载 IPA（本记录撰写时未验包、未真机测）。
- 真机验收点：装 build 13 后，在「已注册但 No device」状态下点「重置眼镜连接（重新注册）」→ Meta AI 里确认注销 → 回 App 应自动跳去重新注册 → 注册完成且眼镜被发现（设备行显示 0051 · connected · compatible）→「建立镜片会话」变亮/自动连上。
