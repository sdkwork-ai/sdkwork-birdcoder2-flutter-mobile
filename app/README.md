# app

BordCoder 的 Flutter 应用：Dart 界面加 Kotlin 原生运行时层。

构建、测试和许可见仓库根目录的 [README.md](../README.md)。

## SDKWork IAM 登录

启动先经过 SDKWork IAM：`IamAuthGate` 只在拿到完整的 `authToken + accessToken`
会话后才挂载产品路由，所以四 Tab 主界面只在登录后可见（新安装随后进入运行环境
设置，已设置好的设备直接进入主界面）。登录、注册、密码找回和上下文选择都使用
`sdkwork_iam_flutter_mobile_auth` 的界面与 `sdkwork_iam_app_sdk` 的 auth 资源。

构建和 `flutter run` 需要一份 IAM profile（本仓库把 `app/env/` 作为本地部署文件，
不提交）：

```bash
cd app
flutter run --dart-define-from-file=env/sdkwork.standalone.production.json
```

`tooling/build-apk.sh` 默认带 `env/sdkwork.standalone.production.json`；用
`SDKWORK_ENV_FILE=<profile>` 可以换一份。缺少 profile 时登录页会明确报配置缺失，
不会退回本地假登录。设计与验证记录见 [docs/design/iam-login.md](../docs/design/iam-login.md)。
