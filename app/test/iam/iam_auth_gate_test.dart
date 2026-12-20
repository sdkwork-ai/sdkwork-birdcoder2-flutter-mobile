// SDKWork IAM is the app's door: no tabbar (the gate child) before a complete
// dual-token session; registration is on the same IAM auth surface; signing out
// returns there.

import 'package:dsh_app/remote/iam/iam_auth_config.dart';
import 'package:dsh_app/remote/iam/iam_auth_data_source.dart';
import 'package:dsh_app/remote/iam/iam_auth_gate.dart';
import 'package:dsh_app/remote/iam/iam_runtime.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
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
  'registerTitle': '注册',
  'registerSubtitle': '创建账号',
  'registerAction': '注册',
  'backToLogin': '返回登录',
  'confirmPasswordLabel': '确认密码',
  'passwordTooShort': '密码太短',
  'confirmMismatch': '两次密码不一致',
  'registerAccountRequired': '请输入邮箱或手机号',
  'registerChannelUnavailable': '暂不支持该账号',
};

class _FakeSource implements IamFlutterMobileAuthDataSource, IamFlutterMobileAuthExtendedDataSource {
  IamFlutterMobileAuthSession? _session;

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

  @override
  Future<IamFlutterMobileLoginResult> signInWithPassword({
    required String password,
    required String username,
    String? accountType,
  }) async {
    if (password != 'secret') throw StateError('invalid credentials');
    _session = _open(username);
    return IamFlutterMobileLoginSessionResult(_session!);
  }

  @override
  Future<IamFlutterMobileLoginResult> register(IamFlutterMobileRegisterDraft draft) async {
    _session = _open(draft.account);
    return IamFlutterMobileLoginSessionResult(_session!);
  }

  @override
  Future<IamFlutterMobileLoginResult> signInWithCode({
    required String account,
    required String code,
    String? accountType,
  }) {
    throw UnsupportedError('code login is not offered');
  }

  @override
  Future<void> requestVerificationCode({
    required String account,
    required IamFlutterMobileVerificationScene scene,
  }) async {}

  @override
  Future<IamFlutterMobileAuthSession> selectLoginContext(Map<String, String> body) async => _session!;

  @override
  Future<void> requestPasswordResetCode(String account) async {}

  @override
  Future<void> resetPassword(IamFlutterMobileAuthResetDraft draft) async {}

  @override
  Future<void> signOut() async => _session = null;
}

Widget _app(IamFlutterMobileAuthController controller) {
  return ProviderScope(
    overrides: [
      iamRuntimeProvider.overrideWith((ref) async => IamRuntime.create(read: (_) async => null, write: (_, _) async {}, delete: (_) async {})),
      iamAuthControllerProvider.overrideWithValue(controller),
      iamAuthMessagesProvider.overrideWith((ref) async => _messages),
      iamAuthRuntimeConfigProvider.overrideWith(
        (ref) async => const IamFlutterMobileAuthRuntimeConfig(
          loginMethods: ['password'],
          registerMethods: ['email', 'phone'],
        ),
      ),
    ],
    child: MaterialApp(
      home: IamAuthGate(
        child: Consumer(
          builder: (context, ref, _) => Scaffold(
            body: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text('tabbar'),
                  TextButton(
                    onPressed: () => ref.read(iamAuthControllerProvider)!.signOut(),
                    child: const Text('退出'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

void main() {
  testWidgets('the tabbar waits for the IAM password sign-in', (tester) async {
    final controller = IamFlutterMobileAuthController(
      service: IamFlutterMobileAuthService(dataSource: _FakeSource()),
    );
    await tester.pumpWidget(_app(controller));
    await tester.pumpAndSettle();

    expect(find.text('tabbar'), findsNothing);
    expect(find.text('登录'), findsWidgets);

    await tester.enterText(find.byType(TextField).at(0), 'alice@example.com');
    await tester.enterText(find.byType(TextField).at(1), 'secret');
    await tester.tap(find.widgetWithText(FilledButton, '登录'));
    await tester.pumpAndSettle();

    expect(find.text('tabbar'), findsOneWidget);
    expect(find.text('登录'), findsNothing);
  });

  testWidgets('registration signs in and lands on the tabbar', (tester) async {
    final controller = IamFlutterMobileAuthController(
      service: IamFlutterMobileAuthService(dataSource: _FakeSource()),
    );
    await tester.pumpWidget(_app(controller));
    await tester.pumpAndSettle();

    await tester.tap(find.text('注册'));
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
    final controller = IamFlutterMobileAuthController(
      service: IamFlutterMobileAuthService(dataSource: _FakeSource()),
    );
    await tester.pumpWidget(_app(controller));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).at(0), 'alice@example.com');
    await tester.enterText(find.byType(TextField).at(1), 'secret');
    await tester.tap(find.widgetWithText(FilledButton, '登录'));
    await tester.pumpAndSettle();
    expect(find.text('tabbar'), findsOneWidget);

    await tester.tap(find.text('退出'));
    await tester.pumpAndSettle();
    expect(find.text('tabbar'), findsNothing);
    expect(find.text('登录'), findsWidgets);
  });

  test('the host policy maps registration and verification flags', () {
    final config = iamAuthRuntimeConfigFromPolicy({
      'registrationEnabled': true,
      'emailRegistrationVerificationRequired': true,
      'phoneRegistrationVerificationRequired': false,
    });
    expect(config.passwordLoginEnabled, isTrue);
    expect(config.registerEnabled, isTrue);
    expect(config.registerMethod('a@example.com'), 'email');
    expect(config.registerMethod('+15551234567'), 'phone');
    expect(config.registerVerificationRequired('a@example.com'), isTrue);
    expect(config.registerVerificationRequired('+15551234567'), isFalse);
    expect(config.codeLoginEnabled, isFalse);
  });

  testWidgets('the IAM auth copy ships with the app', (tester) async {
    final raw = await rootBundle.loadString(
      'packages/sdkwork_iam_flutter_mobile_auth/lib/src/i18n/zh-CN/iam/auth/auth.arb',
    );
    final messages = iamAuthMessagesFromArb(raw);
    expect(messages['title'], isNotEmpty);
    expect(messages['registerLink'], isNotEmpty);
  });

  test('credential-entry failures show the server detail, not the SDK JSON', () {
    expect(
      iamAuthErrorText(
        Exception(
          'SDKWork request failed (401): {"detail":"invalid username or password","code":40101}',
        ),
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
  });
}
