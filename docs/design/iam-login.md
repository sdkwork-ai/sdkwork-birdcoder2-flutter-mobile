# SDKWork IAM 登录与注册

产品首页（四 Tab：`RootGate` → `ModeHome` → `HomeShell(tabs:)`）由 SDKWork IAM
登录门保护：**IAM 登录验证界面是默认首屏**，不经过运行环境设置、官方下载渠道提示等
引导页；**登录验证成功后直接进入四 Tab 首页**（任务 / 定时任务 / 发现 / 我的）。
已登录设备启动后直接停在 IAM 登录门，登录后直达四 Tab 首页，并由
`RemoteAutoConnect` 按 SDKWork IAM 设备授权目录（`api.birdcoder.com`）自动选择在线的
ds-harness-remote 主机建立连接，无需扫码配对。

规范依据：`sdkwork-specs` 的 `IAM_LOGIN_INTEGRATION_SPEC.md`、`IAM_SSO_SPEC.md`、
`IAM_SPEC.md`、`APP_SDK_INTEGRATION_SPEC.md`、`APP_ACCESS_TOKEN_SPEC.md`、
`ENVIRONMENT_SPEC.md`。

## 1. 结构

```text
MaterialApp.home
  └─ RootGate                       app/lib/ui/shell/root_gate.dart
       └─ gate(...)                 app/lib/app.dart 传入 IamAuthGate（包住整棵根）
            └─ IamAuthGate          app/lib/remote/iam/iam_auth_gate.dart
                 ├─ IamAuthSplash   运行时/策略/文案未就绪
                 ├─ IamAuthNotice   登录入口 UNAVAILABLE / SSO / 读取失败重试
                 ├─ IamLoginScreen                      登录（应用自有移动端布局）
                 │    ├─ 忘记密码 → IamFlutterMobileAuthForgotPasswordScreen
                 │    ├─ 注册     → IamFlutterMobileAuthRegisterScreen
                 │    └─ 上下文选择 → IamFlutterMobileAuthContextSelectionScreen
                 └─ RemoteAutoConnect → ModeHome       仅有完整双 token 会话时才渲染
                      └─ ModeHome  四 Tab 首页（ui/remote/remote_auto_connect.dart）
```

- 登录态来自 `IamRuntime.contextStore` 与 `IamFlutterMobileAuthController`，不来自缓存的
  user/profile；退出、刷新失败、账号切换后同时失效并重新读它。
- 启动时 `IamRuntime.initialize()` 先写入本次构建的公共 `Access-Token`，再恢复并校验
  持久化会话（`auth/sessions/current`）。不完整、被撤销、离线或格式错误的会话一律清除
  并回到匿名态。
- 有 `gate` 的根（生产构建）跳过全部 onboarding 页面：登录门前不插入运行环境设置或
  官方下载渠道提示页，登录成功后 IAM 门直接挂载 `ModeHome`。
- 登录后 `RemoteAutoConnect` 监听 `relayAccountProvider`：IAM 会话经
  `syncIamRemoteSession` 注册设备并拉取设备目录（`api.birdcoder.com`，app-api 设备
  授权），自动把首个在线且身份键可信的远程主机设为活动主机并连接；首次连接自动固定
  目录返回的指纹，`keyChanged` 的主机永不自动信任，已选主机仍在目录中时保持不变。
- `IamAuthGate` 也包住网页模式：两种界面都必须先通过 IAM。
- 登录表单由 `app/lib/remote/iam/iam_login_screen.dart` 的 `IamLoginScreen` 渲染（iOS /
  Android / 鸿蒙共用同一 Flutter 界面），替代 IAM 包的通用 `IamFlutterMobileAuthScreen`：
  - 品牌区（`BrandMark` + `iamLoginTitle` / `iamLoginSubtitle`）；
  - 登录方式图标行：手机号验证码、邮箱验证码、用户名密码（`Icons.password_rounded`），
    只列出 runtime/verification policy 开启的方式；只开启一种时不显示图标行；
  - 圆角输入框 + 验证码后缀「获取验证码 / 重新发送」+ 密码可见性切换；
  - 服务协议勾选（`iamLoginAgreement`，未勾选提交时提示 `iamLoginAgreementRequired` 且
    不发起登录）；主按钮 `iamLoginSubmit`；忘记密码与注册入口按策略显示；
  - 文案全部来自应用 l10n 的 `iamLogin*` / `iamError*`；控制器、策略、登录上下文挑战、
    注册 / 忘记密码 / 上下文选择路由仍由 IAM 包承担；手机号或邮箱验证码登录调用
    `signInWithCode`，用户名密码登录调用 `signIn`。

## 2. 登录入口与账号范围策略

`IamAuthRuntimePolicy`（`app/lib/remote/iam/iam_auth_config.dart`）从服务端读取：

- `GET /app/v3/api/system/iam/runtime`（`system.iamRuntimeRetrieve`）是权威来源：
  - `auth.loginEntry.state`：只有显式 `LOCAL` 才打开集成登录页；`SSO` 与 `UNAVAILABLE`、
    缺失、未知状态或读取失败都渲染不可用/重试态，**绝不回退本地密码表单**。
  - `accountScopePolicy`：个人/企业登录与注册开关；注册通道只在对应登录通道开启时生效；
    两个登录通道都关闭时渲染不可用态。
  - `auth.loginMethods` / `registerMethods` / `recoveryMethods` / `oauthLoginEnabled`。
- `GET /app/v3/api/system/iam/verification_policy`
  （`system.iamVerificationPolicyRetrieve`）补充验证码登录与邮箱/手机注册验证要求；读取
  失败时验证码相关通道保持关闭，不凭客户端默认值放开。
- `IamFlutterMobileAuthRuntimeConfig` 直接交给 `sdkwork_iam_flutter_mobile_auth` 的宿主
  组合层，由包内的策略解析决定显示哪些通道、是否渲染个人/企业选择以及注册入口；界面
  不自行重复实现账号范围判定。

密码登录：`APP` SDK `auth.sessionsCreate`（`POST /app/v3/api/auth/sessions`），只带公共
`Access-Token`，不发送 `Authorization`、租户或组织选择头。生成命令的 `toJson()` 会写出
全部字段（包括为 null 的 `tenantId` / `organizationId`），IAM app API 对 credential-entry
请求体里出现 context selector 字段一律拒绝，因此数据源用 `_SessionCreateCommand` 只发送
该 grant 实际使用的字段（含 `loginScope`）。验证码登录使用同一命令的 `email_code` /
`phone_code` grant，只在服务端策略允许时由界面提供。

登录可能出现登录上下文选择挑战（个人 / 组织）；挑战不是会话，只有 continuation 成功后
才提交 token 并进入产品。会话写入顺序：校验响应 → 写安全存储 → 写 context store → 更新
token manager；任何一步失败都回滚到上一份会话，不留下半套 token。

## 3. 注册与验证码

`IamAuthDataSource` 同时实现 `IamFlutterMobileAuthDataSource` 与
`IamFlutterMobileAuthExtendedDataSource`：

- 注册：`auth.registrationsCreate`，按 `draft.channel` 发送 `username` / `email` /
  `phone`，并原样发送 `password`、`confirmPassword`（不复制确认密码）；企业注册发送
  `accountType: enterprise` 与 `organizationName`。
- 验证码：`auth.verificationCodeRequestsCreate`，body 为
  `{account, target, scene: LOGIN|REGISTER|RESET_PASSWORD}`。IAM 的 app API 负责把验证码
  交给 messaging。
- 登录方式与注册入口由第 2 节的 runtime/verification policy 决定；读取失败时不编造通用
  默认值。
- 服务端稳定错误码（`iam_personal_login_disabled`、`iam_enterprise_login_disabled`、
  `iam_enterprise_membership_required`、`iam_account_type_invalid`、注册/组织名称/密码/
  验证码/限流等）映射为本地化文案，不吞错也不折叠成“账号或密码不正确”。

## 4. 会话刷新与登出

- `IamAuthDataSource.refreshSession()` 用当前 `refreshToken` 调
  `auth.sessionsRefresh`，并发调用合并为一次；刷新响应未返回新 refreshToken 时保留原值；
  成功的双 token 会话按第 2 节顺序原子提交并更新客户端。
- `IamAuthGate` 在登录后按访问令牌 `exp` 提前 60 秒调度刷新；瞬时错误（429/5xx/网络）
  做有界退避重试，最终失败经唯一终端清理路径清除 token manager、context store、安全存储
  并回到登录页。
- 「我的 › 退出登录」调用同一个 `IamFlutterMobileAuthController.signOut()`：优先用
  refresh token 调 `auth.sessions/current/logout`，失败再尝试
  `auth.sessions/current` DELETE；无论远端是否成功都清空本地会话并恢复公共
  `Access-Token`，`IamAuthGate` 收到未登录态后回到登录页。

## 5. 构建配置

Flutter profile 文件：`app/env/sdkwork.<deployment-profile>.<environment>.json`，由标准
`oem-build-context.mjs --root . --oem-domain birdcoder.com` 从 `etc/oem/`、`etc/topology/`
与 `etc/client-env.materialization.json` 物化，通过 `--dart-define-from-file` 编译进包。
public `Access-Token` 随 `etc/oem/birdcoder/oem.json` 的 surface anchor 与 profile
生成，不是秘密，可以随包分发；会话 token/refresh token 仍只存安全存储。
OEM 打包与回读校验见 [`oem-flutter.md`](oem-flutter.md)。

`tooling/build-apk.sh` 在 OEM-hosting 根上要求显式 `--oem-domain`（或 `SDKWORK_OEM_DOMAIN`），
并默认使用 `standalone.production`：

```text
--dart-define-from-file=env/sdkwork.standalone.production.json
```

可用 `--sdkwork-profile <profileId>` 选择十套标准 profile 之一；`--dry-run` 会先校验
build context 与 access-token hook。`flutter run` 时手动带
`--dart-define-from-file=env/sdkwork.standalone.production.json`（或 development profile）。

当前本机 profile 指向 `https://api.birdcoder.com`，deploy application anchor 为
`381764687714324480`，tenant `100001`、organization `0`。

读取这些 define 的代码在 `app/lib/remote/iam/iam_runtime_env.dart`：核心包的
`resolveSdkworkRuntimeEnv()` 在非 const 上下文调用 `String.fromEnvironment`，Dart
运行时只返回空默认值；本应用用顶层 const 读取，再构造同一个 `SdkworkRuntimeEnv`，
否则登录客户端会拿到空的 API 地址。

缺少 profile 时 `IamAuthGate` 显示「IAM 配置缺失」而不是退回本地假登录；生产构建
必须带 profile。

## 6. 验证

```bash
(cd app && flutter analyze)
(cd app && flutter test test/iam/iam_auth_gate_test.dart test/remote/iam_auth_gate_test.dart test/tabs/pages_test.dart test/shell/main_tab_test.dart)
python3 app/tool/l10n_merge.py --check
```

- `iam_auth_gate_test.dart`：未登录不出现产品；服务协议未勾选不登录；密码登录直接进入
  产品；手机号验证码获取与登录；手机号 / 邮箱 / 用户名密码三种方式图标切换；注册成功后
  进入产品；退出回到登录；`LOCAL` / `SSO` / `UNAVAILABLE` 与读取失败重试；账号范围/验证
  策略映射；错误码映射；并发刷新合并与 refreshToken 保留。
- 真机还需要验证：安全存储写入/恢复、冷启动直接进产品、真机输入法下的表单、退出后
  重新登录、注册后被 IAM 服务端接收、令牌到期前自动刷新。
