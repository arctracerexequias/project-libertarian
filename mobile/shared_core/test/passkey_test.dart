import 'dart:convert';
import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:passkeys/authenticator.dart';
import 'package:passkeys/types.dart';
import 'package:shared_core/passkey_service.dart';
import 'package:shared_core/passkeys_screen.dart';

class Adapter implements HttpClientAdapter {
  final calls = <RequestOptions>[];
  bool failFinish = false;
  @override
  Future<ResponseBody> fetch(RequestOptions request, Stream<Uint8List>? stream,
      Future<void>? cancelFuture) async {
    calls.add(request);
    final begin = request.path.endsWith('/begin');
    final body = begin
        ? {
            'challenge_id': 'one-use-id',
            'options': {
              'challenge': 'Y2hhbGxlbmdl',
              'rpId': 'login.example.com',
              'rp': {'id': 'login.example.com', 'name': 'ODG'},
              'user': {'id': 'dXNlcg', 'name': 'User', 'displayName': 'User'},
              'userVerification': 'required',
              'authenticatorSelection': {
                'residentKey': 'required',
                'userVerification': 'required'
              },
            },
          }
        : {
            'token': 'session-token',
            'user': {'id': 'user'}
          };
    return ResponseBody.fromString(
        jsonEncode(body), !begin && failFinish ? 400 : 200,
        headers: {
          Headers.contentTypeHeader: ['application/json']
        });
  }

  @override
  void close({bool force = false}) {}
}

class Authenticator implements PasskeyAuthenticator {
  bool cancel = false;
  AuthenticateRequestType? loginRequest;
  RegisterRequestType? registrationRequest;
  @override
  Future<AuthenticateResponseType> authenticate(
      AuthenticateRequestType request) async {
    loginRequest = request;
    if (cancel) throw PasskeyAuthCancelledException();
    return const AuthenticateResponseType(
        id: 'aWQ',
        rawId: 'aWQ',
        clientDataJSON: 'Y2xpZW50',
        authenticatorData: 'YXV0aA',
        signature: 'c2ln',
        userHandle: 'dXNlcg');
  }

  @override
  Future<RegisterResponseType> register(RegisterRequestType request) async {
    registrationRequest = request;
    return const RegisterResponseType(
        id: 'aWQ',
        rawId: 'aWQ',
        clientDataJSON: 'Y2xpZW50',
        attestationObject: 'YXR0',
        transports: ['internal']);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class ScreenService extends PasskeyService {
  bool available = true;
  bool cancel = false;
  String? password;
  final keys = <Map<String, dynamic>>[];
  @override
  Future<bool> isAvailable() async => available;
  @override
  Future<List<Map<String, dynamic>>> list() async => List.of(keys);
  @override
  Future<void> enroll(String label, String password) async {
    if (cancel) throw PasskeyAuthCancelledException();
    this.password = password;
    keys.add({'id': 'key-id', 'label': label});
  }

  @override
  Future<void> remove(String id, String password) async {
    this.password = password;
    keys.removeWhere((key) => key['id'] == id);
  }
}

void main() {
  test('login submits native signed credential with server challenge ID',
      () async {
    final adapter = Adapter();
    final native = Authenticator();
    final dio = Dio(BaseOptions(validateStatus: (_) => true))
      ..httpClientAdapter = adapter;
    final session =
        await PasskeyService(dio: dio, authenticator: native).signIn();
    expect(session['token'], 'session-token');
    expect(native.loginRequest!.userVerification, 'required');
    expect(native.loginRequest!.preferImmediatelyAvailableCredentials, false);
    expect(adapter.calls.last.data['challenge_id'], 'one-use-id');
    expect(
        adapter.calls.last.data['credential']['response']['signature'], 'c2ln');
  });
  test('enrollment confirms password only at begin and requires resident key',
      () async {
    final adapter = Adapter();
    final native = Authenticator();
    final dio = Dio()..httpClientAdapter = adapter;
    await PasskeyService(dio: dio, authenticator: native)
        .enroll('My phone', 'password');
    expect(adapter.calls.first.data,
        {'label': 'My phone', 'password': 'password'});
    expect(adapter.calls.last.data.containsKey('password'), false);
    expect(
        native.registrationRequest!.toJson()['authenticatorSelection']
            ['residentKey'],
        'required');
    expect(
        adapter.calls.last.data['credential']['response']['attestationObject'],
        'YXR0');
  });
  test('cancelled native login never calls finish', () async {
    final adapter = Adapter();
    final native = Authenticator()..cancel = true;
    final dio = Dio()..httpClientAdapter = adapter;
    await expectLater(PasskeyService(dio: dio, authenticator: native).signIn(),
        throwsA(isA<PasskeyAuthCancelledException>()));
    expect(adapter.calls.length, 1);
  });
  test('failed verification never returns a session', () async {
    final adapter = Adapter()..failFinish = true;
    final dio = Dio(BaseOptions(validateStatus: (_) => true))
      ..httpClientAdapter = adapter;
    await expectLater(
        PasskeyService(dio: dio, authenticator: Authenticator()).signIn(),
        throwsA(isA<PasskeyFailure>()));
  });
  testWidgets('disabled passkeys keep password fallback visible',
      (tester) async {
    final service = ScreenService()..available = false;
    await tester
        .pumpWidget(MaterialApp(home: PasskeysScreen(service: service)));
    await tester.pumpAndSettle();
    expect(find.textContaining('continue signing in with your password'),
        findsOneWidget);
    expect(find.text('Add a passkey'), findsNothing);
  });
  testWidgets('add and remove require password confirmation', (tester) async {
    final service = ScreenService();
    await tester
        .pumpWidget(MaterialApp(home: PasskeysScreen(service: service)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add a passkey'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(find.text('Enter your password'), findsOneWidget);
    await tester.enterText(find.byType(TextFormField).first, 'My phone');
    await tester.enterText(find.byType(TextFormField).last, 'secret');
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(service.password, 'secret');
    expect(find.text('My phone'), findsOneWidget);
    await tester.tap(find.byTooltip('Remove passkey'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField), 'confirm');
    await tester.tap(find.text('Remove'));
    await tester.pumpAndSettle();
    expect(service.password, 'confirm');
    expect(find.text('No passkeys added yet.'), findsOneWidget);
  });
  testWidgets('cancelled enrollment leaves screen usable', (tester) async {
    final service = ScreenService()..cancel = true;
    await tester
        .pumpWidget(MaterialApp(home: PasskeysScreen(service: service)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add a passkey'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).first, 'Phone');
    await tester.enterText(find.byType(TextFormField).last, 'secret');
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.text('No passkeys added yet.'), findsOneWidget);
    expect(find.text('Passkey added'), findsNothing);
  });
}
