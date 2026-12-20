# app

BordCoder 的 Flutter 应用：共享 Dart 界面与 Riverpod 状态（`lib/`），以及 Android（`android/` Kotlin）、iOS（`ios/` Swift/WidgetKit）、HarmonyOS（`ohos/` ArkTS）三端原生宿主。

- 全局架构与按功能找文件矩阵：[docs/architecture.md](../docs/architecture.md)
- 构建、验证与贡献契约：[README.md](../README.md)、[CONTRIBUTING.md](../CONTRIBUTING.md)
- iOS / HarmonyOS 工程说明：[ios/README.md](ios/README.md)、[ohos/README.md](ohos/README.md)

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

## 常用检查

```sh
(cd app && flutter pub get && flutter analyze && flutter test)
python3 app/tool/l10n_merge.py --check
python3 app/tool/guide_sync.py --check
```

## 手工串门文字评测（`tool/social_visit_eval.dart`）

不纳入普通 CI；使用真实模型生成外出名片与串门对白供人工评分（产物写入 `app/build/social-visit-eval/<UTC时间戳>.md`，比较模式另出 `-reveal.md`）：

```sh
cd app && flutter pub get
DEEPSEEK_API_KEY=... SOCIAL_VISIT_CASE=rain-tea dart tool/social_visit_eval.dart
DEEPSEEK_API_KEY=... SOCIAL_VISIT_CASE=rain-tea SOCIAL_VISIT_COMPARE=1 dart tool/social_visit_eval.dart
```

- `DEEPSEEK_API_KEY`：必需（缺省打印跳过并以 0 退出）。
- `SOCIAL_VISIT_CASE`：精确匹配 `test/companion/social/fixtures/visit_cases.json` 的 `id`（省略则全量运行）。
- `SOCIAL_VISIT_COMPARE=1`：A/B 盲评整段与逐轮生成（脚本底层调 `flutter test --no-pub tool/social_visit_eval_test.dart`）。
