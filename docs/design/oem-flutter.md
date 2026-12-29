# Flutter OEM 绑定、打包与部署

本 Flutter 根按 `sdkwork-specs` 的 `OEM_DEPLOYMENT_SPEC.md`、`OEM_SURFACE_CONFIG_SPEC.md`、
`FLUTTER_APP_MOBILE_ARCHITECTURE_SPEC.md` §9.2 与 `OEM_BRANDING_SPEC.md` 接入 OEM 标准。
一个构建只选择一个 release-enabled 绑定；OEM 选择只接受显式域名输入
`--oem-domain <domain>` 或 `SDKWORK_OEM_DOMAIN`，不接受 binding key、`--oem <key>` 或
catalog default 作为发布选择。

## 1. 声明与生成物

- 能力声明：`etc/oem/oem.catalog.json`；当前默认绑定
  `etc/oem/birdcoder/oem.json`（`birdcoder.com`，租户 `100001`，Flutter surface
  `sdkwork-birdcoder2-flutter-mobile`，`runtimeTarget: flutter-android`）。当前
  `etc/client-env.materialization.json` 只声明这一个 Android surface；iOS/OHOS/桌面目标若要
  纳入 OEM 发布，必须先在绑定中登记各自 `runtimeTarget` 的独立锚点并新增 surface，不能复用
  Android 锚点或共用同一 carrier 冒充。
- 品牌家族与部署索引：`etc/brand-domains.json`、`etc/sdkwork.deployment.config.json`。
- 客户端声明：`etc/client-env.materialization.json` 声明 Flutter surface（`format: "flutter"`，
  `root: "app"`，规范 carrier 为 `app/env/sdkwork.<profileId>.json`）。APP ID/租户/锚点来自
  绑定，不写进业务 Dart 常量或 Gradle/Xcode 配置。
- 十套标准 profile 的 resolved topology 位于 `etc/topology/<profileId>.env`；标准 carrier 位于
  `app/env/sdkwork.<profileId>.json`；域名命名配置集位于
  `etc/oem/birdcoder/config/birdcoder.com/birdcoder.com.<surfaceId>.<profileId>.json` 与
  `birdcoder.com.manifest.json`，由标准工具生成，禁止手改。
- `app/lib/remote/iam/iam_runtime_env.dart` 通过顶层 `String.fromEnvironment` 读取当前 carrier
  的 IAM/OEM 身份（`SDKWORK_OEM`、`SDKWORK_OEM_DOMAIN`、`SDKWORK_OEM_BINDING_SHA256`、
  `SDKWORK_BRAND_NAME`、`SDKWORK_PRIMARY_DOMAIN`），只用于显示/诊断，不作为第二选择权威或凭据。

常用生成/检查（使用工作区内的 `sdkwork-specs` 工具，可用 `SDKWORK_SPECS_ROOT` 指定位置）：

```sh
node ../sdkwork-specs/tools/oem-build-context.mjs --root . --oem-domain birdcoder.com
node ../sdkwork-specs/tools/oem-build-context.mjs --root . --oem-domain birdcoder.com --check
node ../sdkwork-specs/tools/check-oem-binding-standard.mjs --root . --all --require-materialized
node ../sdkwork-specs/tools/check-brand-domains.mjs --root .
node ../sdkwork-specs/tools/release-access-token-hook.mjs --root . --app-root app \
  --profile standalone.production --oem-domain birdcoder.com
```

## 2. 打包

标准包入口为 `sdkwork-specs/tools/package-flutter-oem.mjs`（`--target apk|appbundle|ipa`），
按“准备 OEM 构建资产 → `flutter build` 仅传所选 carrier → 复制到
`dist/oem/<domain>/<profileId>/<surfaceId>/` → 回读校验 → 写 `.oem.json` 旁车 → 清理生成资产”
执行。本仓库的 `tooling/build-apk.sh` 是 Android 专用包装脚本，在同一顺序上追加多 flavor、
构建号、运行时/伴生包与 aapt2 校验；签名与打包后不得改写 token 或 API 根。

`tooling/build-apk.sh` 是 Android APK 构建入口，新增：

```sh
tooling/build-apk.sh --oem-domain birdcoder.com --sdkwork-profile standalone.production \
  --surface sdkwork-birdcoder2-flutter-mobile
```

- 根存在 `etc/oem/oem.catalog.json` 时必须有显式 OEM domain（`--oem-domain` 或
  `SDKWORK_OEM_DOMAIN`）；缺失在编译前失败并提示标准 OEM 配置路径。
- 编译前调用标准 `prepare-flutter-oem-build.mjs`：物化/校验 build context、执行
  release-access-token preflight、校验域名配置与 carrier 字节一致，并生成
  `app/assets/sdkwork/oem-build-record.json` 与 `app/assets/sdkwork/oem-runtime-env.json`
  打包进 Flutter asset bundle；退出时自动清理这两个源生成文件。
- Flutter 只接收 `--dart-define-from-file=env/sdkwork.<profileId>.json`，不事后改写
  API origin/品牌/公开 token。
- 每个 APK 复制到域隔离目录
  `dist/oem/<domain>/<profileId>/<surfaceId>/<domain>-<name>-<flavor>-<mode>.apk`，并写出
  `.oem.json` 元数据；随后对实际 APK 运行标准 `check-flutter-oem-artifact.mjs` 回读校验，
  任何 OEM/域名/摘要/profile/runtimeTarget/carrier 不一致立即失败。
- `tooling/build-apk.sh --dry-run` 仍校验 build context 与 token hook 并打印命令。

## 3. 部署与发布

`release-apk.yml` 的 `workflow_dispatch` 输入新增 `oem_domain`（可回退仓库变量
`SDKWORK_OEM_DOMAIN`），在构建前要求非空，构建命令携带同一 domain；打包后再次用
`check-flutter-oem-artifact.mjs` 对隔离目录中的 release/debug APK 回读校验，并打印通过校验的
OEM 配置路径。上传的资产名带所选域名（`<domain>-<version>-arm64.apk`）并附带
`.oem.json` 身份元数据和 `SHA256SUMS`；不会把另一 OEM 或缺少/过期 build record 的 APK
上传发布。

移动真机分发/商店上传沿用同一 domain 校验：不得在打包后重写 token 或 API 根；Android
签名、包名、图标与展示名遵循 `OEM_BRANDING_SPEC.md` 与宿主配置，密钥不进入仓库或产物。
后续为 iOS/OHOS/桌面增加发布 surface 时，同样使用
`package-flutter-oem.mjs`/`check-flutter-oem-artifact.mjs` 的 prepare → carrier build → 隔离输出
→ 回读校验顺序，上传前必须再次用同一显式 domain 校验释放产物。

## 4. 验证

```sh
node ../sdkwork-specs/tools/check-oem-binding-standard.mjs --root . --all --require-materialized
node ../sdkwork-specs/tools/oem-build-context.mjs --root . --oem-domain birdcoder.com --check
node ../sdkwork-specs/tools/release-access-token-hook.mjs --root . --app-root app \
  --profile standalone.production --oem-domain birdcoder.com
# 标准打包入口（任意声明过的目标）：
node ../sdkwork-specs/tools/package-flutter-oem.mjs --root . --app-root app \
  --oem-domain birdcoder.com --surface sdkwork-birdcoder2-flutter-mobile \
  --profile standalone.production --target apk
# 真实 APK 或解包目录：
node ../sdkwork-specs/tools/check-flutter-oem-artifact.mjs --root . --artifact <apk|dir> \
  --oem-domain birdcoder.com --surface sdkwork-birdcoder2-flutter-mobile --profile standalone.production
```

真机打包/签名/上传仍以 CI 真机或 release runner 输出为准；本仓库单测只能证明配置、生成链与
可替换的 shell/工具编排行为。
