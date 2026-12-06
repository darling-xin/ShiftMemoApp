# KyleDesk — Kyle 的私人工作台与生活手账（无 Mac 也能装到 iPhone）

这是一个纯 SwiftUI + SwiftData 的 iOS 17+ 个人专属应用（今日与明日班次、次日天气与穿衣建议、三表排班速查与 OCR 表格解析、订阅/倒数、生活备忘）。仓库自带 GitHub Actions 配置：**无需 Mac**，在云端 macOS 上编译出 IPA，你在 Windows 上装进 iPhone。

## 一、构建 IPA（GitHub Actions）

1. 打开仓库的 **Actions** 标签页 → 左侧选择 **Build iOS IPA**。
2. 点 **Run workflow**（或在 `main` 分支推送/合并 PR 时自动触发）。
3. 等待约 5–10 分钟，任务变绿后进入该次运行页面，底部 **Artifacts** 里下载 `KyleDesk-ipa`。
4. 解压得到 `KyleDesk.ipa`（未签名）。

## 二、装进 iPhone（免费 Apple ID 侧载）

任选其一，两个工具都在 Windows 上运行，需要 iPhone 用数据线连电脑并信任这台电脑。

**方案 A：Sideloadly（一次性安装，最简单）**
1. 下载并安装 [Sideloadly](https://sideloadly.io/) 与 [Apple Devices](https://apps.microsoft.com/detail/9np3dq4kmb4g)（或 iTunes）。
2. 打开 Sideloadly，把 `KyleDesk.ipa` 拖进窗口。
3. 填入你的 Apple ID（建议用专门的小号），勾选 **Sideloadly 的 "Sign"**，点击 **Start**。
4. 手机上：设置 → 通用 → VPN 与设备管理 → 信任你的开发者证书。
5. 装好后 App 有效期 **7 天**，到期需要重新连接电脑重签一次。

**方案 B：AltStore（可后台自动续签）**
1. 在 Windows 安装 [AltServer](https://altstore.io/)，并安装 iCloud for Windows。
2. 用数据线连手机，AltServer → Install AltStore → 选你的 iPhone，登录 Apple ID。
3. 手机上打开 AltStore → **My Apps** → 左上角 **+** → 选择下载好的 `KyleDesk.ipa`。
4. AltStore 会在同一 Wi-Fi 下自动在到期前续签，7 天限制基本无感。

> 免费 Apple ID 的三个限制：单个 App 7 天有效、同一个账号最多同时装 3 个自签 App、需要电脑参与（Sideloadly 每次重签 / AltStore 靠 AltServer 常驻）。
> 注：应用保留原有 Bundle Identifier (`com.personal.ShiftMemoApp`)，直接覆盖安装即可保留此前录入的排班与生活备忘数据。

## 三、改代码后重新构建

```bash
git add .
git commit -m "你的改动说明"
git push
```

推送后 Actions 自动重新构建，下载新的 IPA 覆盖安装即可（数据不会丢，App 内使用 SwiftData 本地存储）。

## 四、常见问题

- **构建失败**：点开 Actions 里红色步骤，把报错日志贴给 AI 让它修，多半是 Swift 编译错误。
- **装上打不开 / 闪退**：先确认已信任证书；再确认 iPhone 系统 ≥ iOS 17。
- **想要不折腾 7 天限制**：加入 Apple Developer Program（¥688/年），改用 TestFlight 分发。

## 五、本地运行（如果你以后有 Mac）

双击 `ShiftMemoApp/ShiftMemoApp.xcodeproj`，Xcode 16+ 打开，`Cmd + R` 运行。工程使用 iOS 26 的 Liquid Glass 与 Vision 表格识别 API，需要 Xcode 26 SDK 才能编译（GitHub Actions 配置的正是 Xcode 26.6）。
