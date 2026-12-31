# 班表与生活助手 (ShiftMemoApp) — iOS SwiftUI 原生项目

这是一个为您定制的 **iOS 17+ SwiftUI + SwiftData + Vision OCR + UserNotifications** 个人专属应用 Demo，同时适配 **Apple Liquid Glass (iOS 26 HIG)** 与 **unslop** 界面设计规范（by Damir Sokolovsky `@heydamir`, CC BY 4.0）。支持 **6 套明亮鲜艳主题配色实时切换**，提供 **iPad Swift Playgrounds（`.swiftpm`）** 与 **Mac Xcode 16+（`.xcodeproj`）** 双版本开箱运行。

---

## 视觉架构（多套明亮鲜艳主题 + unslop + Apple Liquid Glass HIG）

- **产品方向**：医院药房第三方人员的个人三表排班速查与下班生活备忘本（明亮、鲜活、条理清晰）。
- **6 套明亮鲜艳主题配色（支持随时切换浅色/深色/跟随系统）**：
  - **元气珊瑚 Coral（默认）**：暖阳西柚红 `#D4351C` / `#FF7459` 配极浅珊瑚白底 `#FFF7F5`
  - **晴空蔚蓝 Sky**：通透电光蓝 `#0062E0` / `#52A8FF` 配天空白底 `#F3F8FF`
  - **薄荷翡翠 Mint**：鲜亮春芽绿 `#007F54` / `#38E0A3` 配青翠淡底 `#F2FCF7`
  - **柠檬暖阳 Sunburst**：向日葵明黄 `#FFB703`（自动匹配高对比深墨前景色 `#1F1500`）配暖光白底 `#FFFDF2`
  - **莓果玫粉 Berry**：鲜果树莓粉 `#CF1B63` / `#FF6FA8` 配柔粉白底 `#FFF5F9`
  - **经典墨蓝 Ink**：沉静深墨蓝 `#1E4E79` / `#5B9BD5` 配冷石板灰底 `#F5F7FA`
  - 所有主题均在「工作排班」右上角调色盘按钮与「导入与我 → 外观与主题配色」中实时同步生效（`UserDefaults` 持久化）。
- **两层材质严格分离（Apple HIG）**：
  - **控制与导航层（Liquid Glass）**：底部标签栏（支持 `.tabBarMinimizeBehavior(.onScrollDown)` 下滑收起）、心愿清单顶部悬浮分段条、排班与想买筛选控制栏、主操作按钮使用 `GlassEffectContainer` + `.glassEffect(.regular.interactive(), in: ...)`，并兼容 iOS 17–18 `.ultraThinMaterial` 高光边缘回退及系统「降低透明度」无障碍模式。
  - **内容层（纯白与轻量淡彩实心卡片）**：排班名单、今日工牌卡、订阅/倒计时方形卡片、影游备忘、想买清单与地点打卡保持实心表面配 `1px` `8%` 细线边框与同心圆角（`16pt → 12pt → 10pt → 6pt`），绝不「玻璃叠玻璃」。
- **专属细节**：全界面以单主色串联视觉焦点，`6px` 鲜明班次圆点区分早/中/夜/休班型，订阅/倒计时方形卡片使用高饱和柔和底色图标徽章，所有金额、天数与日期采用 `.monospacedDigit()` 等宽对齐。

---

## 项目结构

```text
├── ShiftMemoApp.swiftpm/         # iPad Swift Playgrounds 专用包（无 Mac 可直接在 iPad 打开）
└── ShiftMemoApp/
    ├── ShiftMemoApp.xcodeproj/   # Mac Xcode 16+ 工程
    └── ShiftMemoApp/
        ├── Theme/ThemeTokens.swift               # ThemeManager、6套明亮配色令牌、主题选择弹窗与 Liquid Glass 封装
        ├── ShiftMemoApp.swift                    # SwiftData 容器初始化 + 前台通知代理
        ├── ContentView.swift                     # 四标签导航 + 动态浅/深色绑定 + iOS 26 滚动收起 TabBar
        ├── Assets.xcassets/                      # AccentColor（珊瑚主色，适配浅/深色）与 AppIcon
        ├── Models/
        │   ├── ShiftModels.swift                 # 三组分类、4大班型解析规则、周一至周日日历工具
        │   ├── MemoModels.swift                  # 电影与游戏备忘模型
        │   └── LifeModels.swift                  # 订阅、生日/自定义倒计时（含自动图标匹配）、想买、想去的地方
        ├── Services/
        │   ├── ScheduleParserService.swift       # Vision OCR 行聚类 + Excel/微信文本/剪贴板解析
        │   ├── ReminderScheduler.swift           # 本地通知调度（无冗余符号，9:00 定时提醒）
        │   └── SampleDataSeeder.swift            # 首次启动示例数据注入
        └── Views/
            ├── Shifts/TodayShiftsView.swift      # 今日/明日工牌、周历、三组分离名单与点按调班
            ├── Import/ScheduleImportView.swift   # 身份绑定、三表导入（相册OCR/剪贴板/文本）与微调
            ├── Life/SubscriptionAndCountdownView.swift # 方形卡片网格（订阅提醒 + 生日/自定义倒计时）
            ├── Life/WishBuyListView.swift        # 想买清单分组、单主色预算占比条与编辑
            ├── Life/PlacesWishlistView.swift     # 想去的地方与当地想玩/想看/想吃打卡
            ├── Life/WishlistHubView.swift        # 心愿清单悬浮玻璃导航
            ├── Memo/MediaMemoListView.swift      # 影游备忘录 + 随机抽签
            ├── Memo/AddMemoSheet.swift           # 影游录入与编辑弹窗
            └── Components/ShiftBadge.swift       # 6px 状态圆点标签与顶部工牌卡
```

---

## 核心功能规则

- **周一至周日周历**：`Calendar.mondayFirst` 严格以周一为第一天、周日为最后一天，支持跨年周日期解析（如 `12/29`–`1/4`）。
- **班型自动识别（优先级：休息 → 夜班 → 中班 → 早班）**：
  - **早班**：`正1`、`正2`、`正3`、`正4`、`正`（所有包含“正”的）、`摆药-艾办`、`调配`、`加药-住院`、`01机-住院`（含 OCR 漏连字符与 `O1机`/`0l机` 容错）
  - **中班**：`中1`、`中2`、`中3`
  - **夜班**：`夜`、`下`、所有带“夜辅”的
  - **休息**：所有带“休”以及带“假”的
- **三张表严格分组**：**见习与第三方人员（默认当前用户组） / 医院人员 / 实习生** 独立展示当日在岗人员、班型与次日班型，点击人员行可快速调班。

---

## 运行方式

### 方式 A：使用 iPad（无需 Mac）
1. 在 iPad App Store 安装免费官方应用 **Swift Playgrounds**（需 iPadOS 17+）。
2. 将 `ShiftMemoApp_iPad_Playgrounds.zip` 解压出的 `ShiftMemoApp.swiftpm` 存入 iPad「文件」App（如「我的 iPad」或 iCloud 云盘）。
3. 在「文件」中点击 `ShiftMemoApp.swiftpm`，即可在 Swift Playgrounds 中直接运行与实时预览。
4. 若需通过 Apple 开发者账号上传到 **TestFlight / App Store Connect**：在左边栏打开 **App Settings**，从相册/文件导入一张自定义图标（App Store 提交要求使用自定义图片而非占位图标），登录开发者账号后点击 **Upload to App Store Connect** 即可。

### 方式 B：使用 Mac（Xcode 16+）
1. 解压 `ShiftMemoApp_XcodeDemo.zip`，双击打开 `ShiftMemoApp/ShiftMemoApp.xcodeproj`。
2. 选择 iPhone 模拟器或真机，按 `Cmd + R` 编译运行（用 Xcode 26 SDK 编译时将自动激活完整系统级 Liquid Glass 效果）。

---

## v0.4 更新说明（拟物桌面手账改版与功能升级）

- **实物拟物 UI 与 unslop 暖调桌面**：白天为暖白手账纸 + 浅棕缝线皮 + 拉丝银铝，夜间为深炭桌垫 + 暗咖皮 + 太空灰钛；背景默认采用克制的低饱和「流体毛玻璃」（iOS 18+ `MeshGradient`），可在首页右上角调色盘随时切换回「静谧手账纸」。
- **11 枚微缩 3D 图标**：5 件穿搭衣物（羽绒服、风衣、卫衣、短袖、雨伞）与 6 枚气象图标已打包进 `Assets.xcassets`。
- **首页模块化布局**：首页右上角 `square.grid.2x2` 可自由拖拽排序或显隐 5 个模块（挂绳工牌 / 微缩气象窗与木质衣架 / 撕页台历与连班电池 / 同班搭子 / 翻页倒计时）。
- **排班洞察、异常自检与日历同步**：
  - 同班搭子严格匹配：`调配` → 早八点半实习生；`中班` → 中1/中2及中班实习生；`01机`/`加药` → 独立岗位无搭子；`正班` → 正1/正2及正班见习第三方人员。
  - 导入预览提供黄点异常自检（如「夜」班次日未接「下」或未识别班型），并支持直接从剪贴板粘贴排班截图进行 OCR。
  - 新增月度班次统计、睡前次日班次/搭子/穿衣通知及 `EventKit` 一键同步至「KyleDesk 排班」系统日历。
- **想买清单 Bug 修复与 60fps 优化**：剥离淘口令与满减券噪点根治个位数价格 Bug；自动抓取并压缩商品封面缩略图；移除 30Hz 全局陀螺仪重绘与常驻大半径 blur，按需挂载翻牌背面。
- **影游自动匹配封面与资料**：新建影游备忘支持免费 iTunes / Steam 公开库自动匹配封面与信息，并可在设置页填入可选的 DeepSeek API Key（仅存本机 Keychain，不随 JSON 备份导出）。
- **一键 JSON 备份与恢复**：在「排班 → 右上角导入与设置」中支持导出/恢复全部 8 类 SwiftData 模型与界面偏好（合并或覆盖）。
- **WidgetKit 小组件与签名说明**：
  - 工程新增 `KyleDeskWidgetExtension`（支持小号/中号桌面组件及锁屏矩形/行内组件），默认**不强制绑定 entitlements 文件**，方便个人免费 Apple ID 直接编译运行（未开启 App Group 时小组件显示预览占位，主 App 绝不崩溃）。
  - 若使用付费开发者账号或支持 App Group 的侧载工具，请在 Xcode 的 **ShiftMemoApp** 与 **KyleDeskWidgetExtension** 两个 Target 的 `Signing & Capabilities` 中勾选同一个 App Group：`group.com.personal.ShiftMemoApp`，即可实现主 App 与桌面/锁屏小组件实时同步。
  - 若使用个人免费 Apple ID 真机调试，请确保在两个 Target 下同时选中你的 Personal Team。

