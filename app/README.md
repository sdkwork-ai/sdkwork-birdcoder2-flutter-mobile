# app

BordCoder 的 Flutter 应用：共享 Dart 界面与 Riverpod 状态（`lib/`），以及 Android（`android/` Kotlin）、iOS（`ios/` Swift/WidgetKit）、HarmonyOS（`ohos/` ArkTS）三端原生宿主。

- 全局架构与按功能找文件矩阵：[docs/architecture.md](../docs/architecture.md)
- 构建、验证与贡献契约：[README.md](../README.md)、[CONTRIBUTING.md](../CONTRIBUTING.md)
- iOS / HarmonyOS 工程说明：[ios/README.md](ios/README.md)、[ohos/README.md](ohos/README.md)

## SDKWork IAM 登录

启动经过 SDKWork IAM：`IamAuthGate` 只在拿到完整的 `authToken + accessToken`
会话后才挂载产品路由。首次安装先完成运行环境设置再登录，登录验证成功后直接进入
四 Tab 主界面（任务 / 定时任务 / 发现 / 我的）；已设置好的设备登录后同样直接进入。
登录、注册、密码找回和上下文选择都使用 `sdkwork_iam_flutter_mobile_auth` 的界面与
`sdkwork_iam_app_sdk` 的 auth 资源，登录入口与账号范围策略来自服务端
`/system/iam/runtime` 元数据。

构建或 `flutter run` 需要一份 IAM profile，由 OEM 标准工具从
`etc/oem/birdcoder/oem.json` 与 `etc/topology/` 物化（十套标准 profile，`app/env/sdkwork.<profileId>.json`）：

```bash
# 物化/校验 OEM build context（显式 domain 选择）
node ../sdkwork-specs/tools/oem-build-context.mjs --root . --oem-domain birdcoder.com
cd app
flutter run --dart-define-from-file=env/sdkwork.standalone.production.json
```

`tooling/build-apk.sh` 在 OEM-hosting 根上要求 `--oem-domain birdcoder.com`（或
`SDKWORK_OEM_DOMAIN`），默认 `standalone.production`，并会在编译前准备、打包后回读校验
OEM build record/carrier，输出到按 domain/profile/surface 隔离的 `dist/oem/`。详细流程见
[docs/design/oem-flutter.md](../docs/design/oem-flutter.md)；缺少 profile 时登录页会明确报
配置缺失，不会退回本地假登录。IAM 设计见 [docs/design/iam-login.md](../docs/design/iam-login.md)。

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
