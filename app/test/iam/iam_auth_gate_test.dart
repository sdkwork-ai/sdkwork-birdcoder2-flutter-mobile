// SDKWork IAM is the app's door: no tabbar (the gate child) before a complete
// dual-token session; registration is on the same IAM auth surface; signing out
// returns there. Server runtime metadata decides the login entry and policy,
// and the session is refreshed before expiry.

import 'dart:async';

import 'package:dsh_app/remote/iam/iam_auth_config.dart';
import 'package:dsh_app/remote/iam/iam_auth_data_source.dart';
import 'package:dsh_app/remote/iam/iam_auth_gate.dart';
import 'package:dsh_app/remote/iam/iam_runtime.dart';
import 'package:dsh_app/ui/theme/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sdkwork_iam_app_sdk/sdkwork_iam_app_sdk.dart';
import 'package:sdkwork_iam_flutter_mobile_auth/sdkwork_iam_flutter_mobile_auth.dart';

const _messages = <String, String>{
  'title': '登录',
  'subtitle': '欢迎回来',
  'accountLabel': '账号',
  'passwordLabel': '密码',
  'submitLabel': '登录',
  'forgotPasswordAction': '忘记密码',
  'registerLink': '注册',
  'showPassword': '显示密码',
  'hidePassword': '隐藏密码',
  'required': '请输入密码',
  'accountRequired': '请输入账号',
  'loginUnavailable': '登录不可用',
  'codeLabel': '验证码',
  'codeRequired': '请输入验证码',
  'codeChannelUnavailable': '该账号不支持验证码',
  'sendCodeAction': '发送验证码',
  'codeSent': '验证码已发送',
  'loginWithCode': '验证码登录',
  'loginWithPassword': '密码登录',
  'registerTitle': '注册',
  'registerSubtitle': '创建账号',
  'registerAction': '注册',
  'backToLogin': '返回登录',
  'confirmPasswordLabel': '确认密码',
  'passwordTooShort': '密码太短',
  'confirmMismatch': '两次密码不一致',
  'registerAccountRequired': '请输入邮箱或手机号',
  'registerChannelUnavailable': '暂不支持该账号',
  'personalChoice': '个人账号',
  'enterpriseChoice': '企业',
  'organizationNameLabel': '组织名称',
  'registerOrganizationNameRequired': '请输入组织名称',
};

const _localPolicy = IamAuthRuntimePolicy(
  loginEntry: IamAuthLoginEntry(state: IamAuthLoginEntryState.local),
  config: IamFlutterMobileAuthRuntimeConfig(loginMethods: ['password'], registerMethods: ['email', 'phone']),
);

class _FakeSource implements IamFlutterMobileAuthDataSource, IamFlutterMobileAuthExtendedDataSource {
  _FakeSource(this.runtime);

  final IamRuntime runtime;
  IamFlutterMobileAuthSession? _session;
  final List<String> requestedCodes = [];

  @override
  IamFlutterMobileAuthSession? get currentSession => _session;

  IamFlutterMobileAuthSession _open(String account) => IamFlutterMobileAuthSession(
    accessToken: 'access-$account',
    authToken: 'auth-$account',
    refreshToken: 'refresh-$account',
    sessionId: 'session-$account',
    userId: 'user-$account',
    tenantId: 'tenant',
    organizationId: null,
    loginScope: 'TENANT',
  );

  Future<IamFlutterMobileLoginSessionResult> _commit(IamFlutterMobileAuthSession session) async {
    await runtime.establishSession(
      accessToken: session.accessToken!,
      authToken: session.authToken!,
      refreshToken: session.refreshToken,
      userId: session.userId!,
      tenantId: session.tenantId!,
      organizationId: session.organizationId,
      loginScope: session.loginScope,
      sessionId: session.sessionId,
    );
    _session = session;
    return IamFlutterMobileLoginSessionResult(session);
  }

  @override
  Future<IamFlutterMobileLoginResult> signInWithPassword({
    required String password,
    required String username,
    String? accountType,
  }) async {
    if (password != 'secret') throw StateError('invalid credentials');
    return _commit(_open(username));
  }

  @override
  Future<IamFlutterMobileLoginResult> register(IamFlutterMobileRegisterDraft draft) async {
    return _commit(_open(draft.account));
  }

  @override
  Future<IamFlutterMobileLoginResult> signInWithCode({
    required String account,
    required String code,
    String? accountType,
  }) async {
    if (code != '123456') throw StateError('invalid code');
    return _commit(_open(account));
  }

  @override
  Future<void> requestVerificationCode({
    required String account,
    required IamFlutterMobileVerificationScene scene,
  }) async {
    requestedCodes.add(account);
  }

  @override
  Future<IamFlutterMobileAuthSession> selectLoginContext(Map<String, String> body) async => _session!;

  @override
  Future<void> requestPasswordResetCode(String account) async {}

  @override
  Future<void> resetPassword(IamFlutterMobileAuthResetDraft draft) async {}

  @override
  Future<void> signOut() async {
    _session = null;
    await runtime.clearSession();
  }
}

IamRuntime _runtime() => IamRuntime.create(read: (_) async => null, write: (_, _) async {}, delete: (_) async {});

Widget _app(
  IamFlutterMobileAuthController controller, {
  IamAuthRuntimePolicy policy = _localPolicy,
  IamRuntime? runtime,
  Future<IamAuthRuntimePolicy> Function()? loadPolicy,
}) {
  final activeRuntime = runtime ?? _runtime();
  return ProviderScope(
    overrides: [
      iamRuntimeProvider.overrideWith((ref) async => activeRuntime),
      iamAuthControllerProvider.overrideWithValue(controller),
      iamAuthMessagesProvider.overrideWith((ref) async => _messages),
      if (loadPolicy != null)
        iamAuthRuntimePolicyProvider.overrideWith((ref) async => loadPolicy())
      else
        iamAuthRuntimePolicyProvider.overrideWith((ref) async => policy),
    ],
    child: MaterialApp(
      theme: buildLightTheme(),
      home: IamAuthGate(
        child: Consumer(
          builder: (context, ref, _) => Scaffold(
            body: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text('tabbar'),
                  TextButton(onPressed: () => ref.read(iamAuthControllerProvider)!.signOut(), child: const Text('退出')),
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

IamFlutterMobileAuthController _controller(IamRuntime runtime, {_FakeSource? source}) =>
    IamFlutterMobileAuthController(service: IamFlutterMobileAuthService(dataSource: source ?? _FakeSource(runtime)));

Future<void> _agree(WidgetTester tester) async {
  await tester.ensureVisible(find.byType(Checkbox));
  await tester.tap(find.byType(Checkbox));
  await tester.pump();
}

void main() {
  testWidgets('the tabbar waits for the IAM password sign-in', (tester) async {
    final runtime = _runtime();
    final controller = _controller(runtime);
    await tester.pumpWidget(_app(controller, runtime: runtime));
    await tester.pumpAndSettle();

    expect(find.text('tabbar'), findsNothing);
    expect(find.text('登录 Birdcoder'), findsOneWidget);
    expect(find.text('登录后继续你的任务和对话。'), findsOneWidget);
    expect(find.text('已阅读并同意 Birdcoder 的《服务协议》和《隐私政策》'), findsOneWidget);

    await tester.enterText(find.byType(TextField).at(0), 'alice@example.com');
    await tester.enterText(find.byType(TextField).at(1), 'secret');
    await tester.tap(find.widgetWithText(FilledButton, '登录'));
    await tester.pumpAndSettle();
    // No session without consenting to the service agreement.
    expect(find.text('请先阅读并同意服务协议和隐私政策'), findsOneWidget);
    expect(find.text('tabbar'), findsNothing);

    await _agree(tester);
    await tester.tap(find.widgetWithText(FilledButton, '登录'));
    await tester.pumpAndSettle();

    expect(find.text('tabbar'), findsOneWidget);
    expect(find.text('登录 Birdcoder'), findsNothing);
  });

  testWidgets('registration signs in and lands on the tabbar', (tester) async {
    final runtime = _runtime();
    final controller = _controller(runtime);
    await tester.pumpWidget(_app(controller, runtime: runtime));
    await tester.pumpAndSettle();

    await tester.ensureVisible(find.text('还没有账号？注册'));
    await tester.tap(find.text('还没有账号？注册'));
    await tester.pumpAndSettle();
    expect(find.text('创建账号'), findsOneWidget);

    await tester.enterText(find.byType(TextField).at(0), 'new@example.com');
    await tester.enterText(find.byType(TextField).at(1), 'Password1!');
    await tester.enterText(find.byType(TextField).at(2), 'Password1!');
    await tester.tap(find.widgetWithText(FilledButton, '注册'));
    await tester.pumpAndSettle();

    expect(find.text('tabbar'), findsOneWidget);
    expect(find.text('创建账号'), findsNothing);
  });

  testWidgets('signing out leaves the tabbar for the IAM door', (tester) async {
    final runtime = _runtime();
    final controller = _controller(runtime);
    await tester.pumpWidget(_app(controller, runtime: runtime));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).at(0), 'alice@example.com');
    await tester.enterText(find.byType(TextField).at(1), 'secret');
    await _agree(tester);
    await tester.tap(find.widgetWithText(FilledButton, '登录'));
    await tester.pumpAndSettle();
    expect(find.text('tabbar'), findsOneWidget);

    await tester.tap(find.text('退出'));
    await tester.pumpAndSettle();
    expect(find.text('tabbar'), findsNothing);
    expect(find.text('登录 Birdcoder'), findsOneWidget);
  });

  testWidgets('phone code login sends a code and signs in with it', (tester) async {
    const policy = IamAuthRuntimePolicy(
      loginEntry: IamAuthLoginEntry(state: IamAuthLoginEntryState.local),
      config: IamFlutterMobileAuthRuntimeConfig(
        loginMethods: ['phoneCode'],
        verificationPolicy: IamFlutterMobileAuthVerificationPolicy(phoneCodeLoginEnabled: true),
      ),
    );
    final runtime = _runtime();
    final source = _FakeSource(runtime);
    final controller = _controller(runtime, source: source);
    await tester.pumpWidget(_app(controller, runtime: runtime, policy: policy));
    await tester.pumpAndSettle();

    expect(find.text('输入手机号完成登录'), findsOneWidget);
    expect(find.byType(TextField), findsNWidgets(2));

    await tester.enterText(find.byType(TextField).at(0), '13800138000');
    await tester.tap(find.widgetWithText(TextButton, '获取验证码'));
    await tester.pumpAndSettle();
    expect(source.requestedCodes, ['13800138000']);
    expect(find.text('验证码已发送'), findsOneWidget);
    expect(find.text('重新发送'), findsOneWidget);

    await tester.enterText(find.byType(TextField).at(1), '123456');
    await _agree(tester);
    await tester.tap(find.widgetWithText(FilledButton, '登录'));
    await tester.pumpAndSettle();

    expect(find.text('tabbar'), findsOneWidget);
  });

  testWidgets('offers phone, email and username-password login icons', (tester) async {
    const policy = IamAuthRuntimePolicy(
      loginEntry: IamAuthLoginEntry(state: IamAuthLoginEntryState.local),
      config: IamFlutterMobileAuthRuntimeConfig(
        loginMethods: ['password', 'emailCode', 'phoneCode'],
        verificationPolicy: IamFlutterMobileAuthVerificationPolicy(
          emailCodeLoginEnabled: true,
          phoneCodeLoginEnabled: true,
        ),
      ),
    );
    final runtime = _runtime();
    final controller = _controller(runtime);
    await tester.pumpWidget(_app(controller, runtime: runtime, policy: policy));
    await tester.pumpAndSettle();

    expect(find.text('手机号登录'), findsOneWidget);
    expect(find.text('邮箱登录'), findsOneWidget);
    expect(find.text('用户名密码登录'), findsOneWidget);
    expect(find.byKey(const ValueKey('iam-method-phone')), findsOneWidget);
    expect(find.byKey(const ValueKey('iam-method-email')), findsOneWidget);
    expect(find.byKey(const ValueKey('iam-method-password')), findsOneWidget);
    // Phone code is the first offered method.
    expect(find.text('输入手机号完成登录'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('iam-method-email')));
    await tester.pumpAndSettle();
    expect(find.text('输入邮箱完成登录'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('iam-method-password')));
    await tester.pumpAndSettle();
    expect(find.text('输入用户名和密码完成登录'), findsOneWidget);
    expect(find.byType(TextField), findsNWidgets(2));

    await tester.enterText(find.byType(TextField).at(0), 'alice');
    await tester.enterText(find.byType(TextField).at(1), 'secret');
    await _agree(tester);
    await tester.tap(find.widgetWithText(FilledButton, '登录'));
    await tester.pumpAndSettle();

    expect(find.text('tabbar'), findsOneWidget);
  });

  testWidgets('a missing login entry shows unavailable without a credential form', (tester) async {
    final runtime = _runtime();
    final controller = _controller(runtime);
    await tester.pumpWidget(
      _app(
        controller,
        runtime: runtime,
        policy: const IamAuthRuntimePolicy(
          loginEntry: IamAuthLoginEntry(state: IamAuthLoginEntryState.unavailable),
          config: IamFlutterMobileAuthRuntimeConfig(loginMethods: ['password']),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('登录暂不可用'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
    expect(find.text('tabbar'), findsNothing);
  });

  testWidgets('SSO login entry does not render local credentials', (tester) async {
    final runtime = _runtime();
    final controller = _controller(runtime);
    await tester.pumpWidget(
      _app(
        controller,
        runtime: runtime,
        policy: const IamAuthRuntimePolicy(
          loginEntry: IamAuthLoginEntry(state: IamAuthLoginEntryState.sso, ssoLoginOrigin: 'https://sso.example.com'),
          config: IamFlutterMobileAuthRuntimeConfig(loginMethods: ['password']),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('需要使用统一登录'), findsOneWidget);
    expect(find.textContaining('https://sso.example.com'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
  });

  testWidgets('a failed runtime policy read retries without showing local credentials', (tester) async {
    var calls = 0;
    final runtime = _runtime();
    final controller = _controller(runtime);
    await tester.pumpWidget(
      _app(
        controller,
        runtime: runtime,
        loadPolicy: () async {
          calls++;
          if (calls == 1) throw StateError('policy endpoint unavailable');
          return _localPolicy;
        },
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('登录暂不可用'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);

    await tester.tap(find.text('重试'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(FilledButton, '登录'), findsOneWidget);
  });

  test('runtime metadata maps login entry, account scope and verification policy', () {
    final policy = iamAuthRuntimePolicyFromMetadata(
      {
        'auth': {
          'loginEntry': {'state': 'LOCAL', 'policyRevision': '3'},
          'loginMethods': ['password'],
          'registerMethods': ['email', 'phone', 'username'],
          'recoveryMethods': ['email', 'phone'],
          'supportsLocalCredentials': true,
        },
        'accountScopePolicy': {
          'personalLoginEnabled': false,
          'enterpriseLoginEnabled': true,
          'personalRegistrationEnabled': true,
          'enterpriseRegistrationEnabled': true,
        },
      },
      verificationPolicy: {
        'registrationEnabled': true,
        'emailCodeLoginEnabled': false,
        'phoneCodeLoginEnabled': true,
        'emailRegistrationVerificationRequired': true,
        'phoneRegistrationVerificationRequired': false,
      },
    );
    expect(policy.loginEntry.state, IamAuthLoginEntryState.local);
    final config = policy.config;
    expect(config.passwordLoginEnabled, isTrue);
    expect(config.loginAccountTypes, ['enterprise']);
    expect(config.registerAccountTypes, ['enterprise']);
    expect(config.emailCodeLoginEnabled, isFalse);
    expect(config.phoneCodeLoginEnabled, isTrue);
    expect(config.codeLoginEnabled, isTrue);
    expect(config.codeLoginChannel('+15551234567'), 'phone');
    expect(config.codeLoginChannel('a@example.com'), isNull);
    expect(config.registerVerificationRequired('a@example.com'), isTrue);
    expect(config.registerVerificationRequired('+15551234567'), isFalse);
  });

  test('missing or unknown login entry resolves to unavailable', () {
    expect(iamAuthRuntimePolicyFromMetadata(const {'auth': {}}).loginEntry.state, IamAuthLoginEntryState.unavailable);
    expect(
      iamAuthRuntimePolicyFromMetadata(const {
        'auth': {
          'loginEntry': {'state': 'SOMETHING_ELSE'},
        },
      }).loginEntry.state,
      IamAuthLoginEntryState.unavailable,
    );
  });

  test('SSO login entry keeps its origin', () {
    final policy = iamAuthRuntimePolicyFromMetadata(const {
      'auth': {
        'loginEntry': {'state': 'SSO', 'ssoLoginOrigin': 'https://sso.example.com', 'ssoAuthorityId': 'authority-1'},
      },
    });
    expect(policy.loginEntry.state, IamAuthLoginEntryState.sso);
    expect(policy.loginEntry.ssoLoginOrigin, 'https://sso.example.com');
  });

  test('disabled login channels resolve unavailable and close registration', () {
    final policy = iamAuthRuntimePolicyFromMetadata(const {
      'auth': {
        'loginEntry': {'state': 'LOCAL'},
        'loginMethods': ['password'],
        'registerMethods': ['email', 'phone'],
      },
      'accountScopePolicy': {
        'personalLoginEnabled': false,
        'enterpriseLoginEnabled': false,
        'personalRegistrationEnabled': true,
        'enterpriseRegistrationEnabled': true,
      },
    });
    expect(policy.config.loginUnavailable, isTrue);
    expect(policy.config.loginAccountTypes, isEmpty);
    expect(policy.config.registerAccountTypes, isEmpty);
  });

  testWidgets('the IAM auth copy ships with the app', (tester) async {
    final raw = await rootBundle.loadString(
      'packages/sdkwork_iam_flutter_mobile_auth/lib/src/i18n/zh-CN/iam/auth/auth.arb',
    );
    final messages = iamAuthMessagesFromArb(raw);
    expect(messages['title'], isNotEmpty);
    expect(messages['registerLink'], isNotEmpty);
  });

  test('credential-entry failures map stable server codes and detail', () {
    expect(
      iamAuthErrorText(
        Exception('SDKWork request failed (401): {"detail":"invalid username or password","code":40101}'),
      ),
      '账号或密码不正确',
    );
    expect(
      iamAuthErrorText(
        Exception(
          'SDKWork request failed (400): {"detail":"password must be 8-64 characters with at least one letter and one digit","code":40001}',
        ),
      ),
      '密码需 8–64 位，且同时包含字母和数字',
    );
    expect(
      iamAuthErrorText(
        Exception(
          'SDKWork request failed (403): {"detail":"personal login is disabled for this application","code":"iam_personal_login_disabled"}',
        ),
      ),
      '此应用已关闭个人账号登录，请使用企业账号。',
    );
    expect(
      iamAuthErrorText(
        Exception(
          'SDKWork request failed (403): {"detail":"enterprise membership required","code":"iam_enterprise_membership_required"}',
        ),
      ),
      '该账号还没有加入任何可用组织，请联系管理员或先完成企业认证。',
    );
  });

  test('refreshSession coalesces concurrent calls and preserves the refresh token', () async {
    final runtime = _runtime();
    await runtime.establishSession(
      accessToken: 'access-1',
      authToken: 'auth-1',
      refreshToken: 'refresh-1',
      userId: 'user-1',
      tenantId: '100001',
      organizationId: '0',
      loginScope: 'TENANT',
      sessionId: 'session-1',
    );
    final completer = Completer<Map<String, dynamic>?>();
    var requestCount = 0;
    final source = IamAuthDataSource(
      client: SdkworkAppClient.withBaseUrl(baseUrl: 'http://127.0.0.1:9'),
      runtime: runtime,
      refreshRequest: (refreshToken) {
        requestCount++;
        expect(refreshToken, 'refresh-1');
        return completer.future;
      },
    );

    final first = source.refreshSession();
    final second = source.refreshSession();
    completer.complete({
      'accessToken': 'access-2',
      'authToken': 'auth-2',
      'context': {
        'userId': 'user-1',
        'tenantId': '100001',
        'organizationId': '0',
        'loginScope': 'TENANT',
        'sessionId': 'session-1',
      },
    });
    await Future.wait([first, second]);

    expect(requestCount, 1);
    final context = runtime.contextStore.current!;
    expect(context.accessToken, 'access-2');
    expect(context.authToken, 'auth-2');
    expect(context.refreshToken, 'refresh-1');
    expect(context.isComplete, isTrue);
  });

  test('token expiry helper reads exp for refresh scheduling only', () {
    // Header {"alg":"none"}, payload {"exp":123}.
    const token = 'eyJhbGciOiJub25lIn0.eyJleHAiOjEyM30.sig';
    expect(iamAccessTokenExpiryMs(token), 123000);
    expect(iamAccessTokenExpiryMs('not-a-jwt'), isNull);
    expect(iamAccessTokenExpiryMs(null), isNull);
  });
}
