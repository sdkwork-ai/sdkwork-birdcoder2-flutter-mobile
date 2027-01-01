# 底部 Tab：任务 / 定时任务 / 发现 / 我的

手机上的主界面从「聊天 + 抽屉」改为底部四个 Tab。参考同类应用的 Tab 结构，但
文案、图标与页面全部用本应用已有的功能和品牌（Birdcoder）。

这四个 Tab 属于登录后的产品路由：启动先经过 SDKWork IAM 登录/注册
（[iam-login.md](iam-login.md)），拿到完整双 token 会话后才挂载本页。

## 结构

```
┌────────────── 任务（HomeShell 里的聊天）──────────────┐
│  ≡   新对话 · 本机           模型胶囊   通话          │
│                                                       │
│                 空状态 / 消息列表 / 输入条              │
├───────────────────────────────────────────────────────┤
│   任务        定时任务        发现         我的          │
└───────────────────────────────────────────────────────┘
```

- **任务**：原来的聊天页与抽屉原样保留。抽屉、快捷面板、通知、分享入口都只属于
  这一页；切换 Tab 时把这两块面板关掉。
- **定时任务**：`SchedulesPage(embedded: true)`，标题「定时任务」，顶部分段
  「任务 / 结果」。「任务」保留原来的搜索与全部 / 已开启 / 已结束筛选；「结果」
  把各任务的 `schedule/history` 汇总成一张最新运行列表（最多 50 条，新的在前），
  点一条优先打开它投递到的对话，对话不在了就回到任务详情。
- **发现**：资料库（全部功能）、专家（Agent 预设）、技能、连接器（插件市场）、
  项目（工作区）。每行都是现有页面，没有为 Tab 新造能力。
- **我的**：账号卡、我的余额、主题色、偏好设置、存储空间、智能设备、关于
  Birdcoder、当前版本、全部设置。

## 显示规则

`HomeShell.tabs` 非空时才启用（`ModeHome` 传入三个页面；测试和宽屏沿用原来的
`HomeShell()`）。底部栏在以下情况收起：

1. 打开了对话（`currentSessionProvider != null`）：输入条占满底部，聊天全屏；
2. 键盘升起：`viewInsets.bottom > 0`；
3. 窗口是 expanded（≥ 840 dp）：保留左侧 rail / sidebar，不再叠一层底部栏；此时
   若停在其它 Tab 会自动回到「任务」。

栏高度为 56 dp 的内容 + 系统底部安全区。页面通过 `_MainTabBody` 在自己的
`MediaQuery` 里加 `MainTabBar.reservedHeight`（64 dp），所以输入条、列表最后一行
都停在玻璃栏上方。底部栏画在 `AdaptiveScaffold` 之后、抽屉 / 快捷面板之前，两个
面板打开时自然盖住它。

Android 返回键：先关快捷面板 / 结束多选 / 关抽屉；在其它 Tab 上则回到「任务」。
任何页面通过 `openSessionInChat` 打开对话时，会先把 `mainTabProvider` 切回「任务」。

## 品牌

应用名、应用图标名称、通知标题、关于页、分享卡、用户指南统一为 **Birdcoder**；
`DSH` 只在指引擎本身时保留（DSH Web、DSH 版本、DSH Remote 等）。

## 文件

- `app/lib/ui/shell/main_tab_bar.dart`：底部栏与四项。
- `app/lib/state/main_tab_state.dart`：当前 Tab（不持久化，启动总在「任务」）。
- `app/lib/ui/shell/home_shell.dart`：`tabs`、`IndexedStack`、栏的显隐与返回键。
- `app/lib/ui/features/schedules_page.dart`：嵌入模式与「结果」。
- `app/lib/state/features_state.dart`：`scheduleRunsProvider`。
- `app/lib/ui/discover/discover_page.dart`、`app/lib/ui/profile/profile_page.dart`。
- `app/lib/l10n/parts/tabs_{zh,en}.arb`：Tab 与两个新页的文案。

## 验证

```
flutter test test/shell/main_tab_test.dart test/tabs/pages_test.dart
python3 app/tool/l10n_merge.py --check
python3 app/tool/guide_sync.py --check
```

Golden 测试（`test/shell/goldens`、`test/community/goldens` 等）在 Linux CI 上
重画：品牌文字从 Birdcoder 改为 Birdcoder，底部栏只在 `HomeShell(tabs:)` 时出现，
使用默认 `HomeShell()` 的既有 golden 不受布局影响。
