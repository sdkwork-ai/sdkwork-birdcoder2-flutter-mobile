# SDKWork IAM 登录与注册

启动顺序：**SDKWork IAM 登录/注册 → 产品路由**。四 Tab 主界面（`RootGate` → `ModeHome`
→ `HomeShell(tabs:)`）只在拿到完整的 `authToken + accessToken` 会话后挂载；首次安装
随后进入运行环境设置，已经设置好的设备登录后直接看到「任务 / 定时任务 / 发现 / 我的」。

规范依据：`sdkwork-specs` 的 `IAM_LOGIN_INTEGRATION_SPEC.md`、`IAM_SPEC.md`、
`APP_SDK_INTEGRATION_SPEC.md`、`APP_ACCESS_TOKEN_SPEC.md`、`ENVIRONMENT_SPEC.md`。

## 1. 结构

```text
MaterialApp.home
  └─ IamAuthGate                     app/lib/remote/iam/iam_auth_gate.dart
       ├─ IamAuthSplash              运行时/IPC/文案未就绪
       ├─ IamFlutterMobileAuthScreen          登录（IAM 包自有 UI）
       │    ├─ 忘记密码 → IamFlutterMobileAuthForgotPasswordScreen
       │    ├─ 注册     → IamFlutterMobileAuthRegisterScreen
       │    └─ 上下文选择 → IamFlutterMobileAuthContextSelectionScreen
       └─ RootGate（产品路由）        仅有完整双 token 会话时才渲染
```

- 登录态来自 `IamRuntime.contextStore`，不来自缓存的 user/profile；退出、刷新失败、
  账号切换后重新读它。
- 启动时 `IamRuntime.initialize()` 先写入本次构建的公共 `Access-Token`，再恢复并
  校验持久化会话（`auth/sessions/current`）。不完整、被撤销、离线或格式错误的会话
  一律清除并回到匿名态。
- `IamAuthGate` 也包住网页模式：两种界面都必须先通过 IAM。

## 2. 登录

- 密码登录：`AppbaseSessionCreateCommand` → `POST /app/v3/api/auth/sessions`（IAM app SDK
  `auth.sessionsCreate`），只带公共 `Access-Token`，不发送 `Authorization`、租户或
  组织选择。
- 生成的 `AppbaseSessionCreateCommand.toJson()` 会写出全部字段（包括为 null 的
  `tenantId` / `organizationId`），IAM app API 对 credential-entry 请求体里出现
  context selector 字段一律拒绝。数据源用 `_PasswordSessionCommand` 只发送
  `grantType`、`username`、`password`；实测 `api.birdcoder.com` 能走到密码校验并
  返回 401，而不是 400。
- 登录可能出现登录上下文选择挑战（个人 / 组织）；挑战不是会话，只有 continuation
  成功后才提交 token 并进入产品。
- 会话写入顺序：校验响应 → 写安全存储 → 写 context store → 更新 token manager。
  任何一步失败都回滚到上一份会话，不留下半套 token。

## 3. 注册

`IamAuthDataSource` 同时实现 `IamFlutterMobileAuthDataSource` 与
`IamFlutterMobileAuthExtendedDataSource`：

- 注册：`auth.registrationsCreate`，按账号类型发送 `email` / `phone`，并原样发送
  `password`、`confirmPassword`（不复制确认密码）。
- 验证码：`auth.verificationCodeRequestsCreate`，body 为
  `{target, scene: REGISTER|LOGIN|RESET_PASSWORD}`。IAM 的 app API 负责把验证码
  交给 messaging（`sdkwork-iam-web-adapter/messaging_verification.rs`）。
- 登录方式与注册入口由主机的
  `GET /app/v3/api/system/iam/verification_policy` 决定：
  `registrationEnabled`、`email/phoneRegistrationVerificationRequired`。
  读不到时使用已验证的 standalone production 策略（邮箱/手机注册、免验证码），
  不把注册入口藏在一次网络抖动后面。
- 当前构建**不提供验证码登录**：生成的 IAM app SDK 的 `sessions.create` 命令没有
  `code` 字段，不能用受批准的调用发送验证码；界面只声明密码登录。

## 4. 构建配置

Flutter profile 文件：`app/env/sdkwork.<deployment-profile>.<environment>.json`，
通过 `--dart-define-from-file` 编译进包。本仓库把 `app/env/` 作为本地部署文件
（`.gitignore`），因此 profile 在本机生成、不提交；公共 `Access-Token` 不是秘密，
可以随包分发。

`tooling/build-apk.sh` 默认带：

```text
--dart-define-from-file=env/sdkwork.standalone.production.json
```

可用 `SDKWORK_ENV_FILE=<profile>` 换一份；`flutter run` 时手动带
`--dart-define-from-file=env/sdkwork.standalone.production.json`。

当前本机 profile 指向 `https://api.birdcoder.com`，deploy application anchor 为
`381764687714324480`，tenant `100001`、organization `0`，与
`https://api.birdcoder.com/app/v3/api/system/iam/verification_policy` 的返回值一致
（密码登录开、注册开、邮箱/手机注册免验证码、验证码登录关）。

读取这些 define 的代码在 `app/lib/remote/iam/iam_runtime_env.dart`：核心包的
`resolveSdkworkRuntimeEnv()` 在非 const 上下文调用 `String.fromEnvironment`，Dart
运行时只返回空默认值；本应用用顶层 const 读取，再构造同一个 `SdkworkRuntimeEnv`，
否则登录客户端会拿到空的 API 地址。

缺少 profile 时 `IamAuthGate` 显示「IAM 配置缺失」而不是退回本地假登录；生产构建
必须带 profile。

## 5. 登出

「我的 › 退出登录」调用同一个 `IamFlutterMobileAuthController.signOut()`：
先用当前会话调用 `auth.sessionsCurrentDelete()`（失败也继续），再清 token manager、
context store 和安全存储里的全部 `sdkwork.iam.session.*`，客户端回到公共
`Access-Token`；`IamAuthGate` 收到未认证状态后回到登录页。

## 6. 验证

```bash
(cd app && flutter analyze)
(cd app && flutter test test/iam/iam_auth_gate_test.dart test/tabs/pages_test.dart)
python3 app/tool/l10n_merge.py --check
```

- `iam_auth_gate_test.dart`：未登录不出现产品；密码登录进入产品；注册成功后进入
  产品；退出回到登录；主机策略映射。
- 真机还需要验证：安全存储写入/恢复、冷启动直接进产品、真机输入法下的表单、退出后
  重新登录、注册后被 IAM 服务端接收。
