import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider_app/screens/dashboard_screen.dart';
import 'package:shared_core/shared_core.dart';

void main() {
  testWidgets(
      'provider dashboard retries and confirms wallet charges on narrow screens',
      (tester) async {
    FlutterSecureStorage.setMockInitialValues({});
    final requests = <String>[];
    final interceptor = InterceptorsWrapper(onRequest: (options, handler) {
      requests.add(options.path);
      handler.resolve(
          Response(requestOptions: options, statusCode: 503, data: {}));
    });
    NetworkService().dio.interceptors.add(interceptor);
    addTearDown(() => NetworkService().dio.interceptors.remove(interceptor));
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(
        builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: const TextScaler.linear(1.6)),
            child: child!),
        home: const DashboardScreen()));
    await tester.pumpAndSettle();
    expect(find.text('Could not load your provider profile. Please retry.'),
        findsOneWidget);
    await tester.ensureVisible(find.text('Retry'));
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(requests.where((path) => path == '/identity/auth/profile'),
        hasLength(2));
    expect(tester.takeException(), isNull);
    await tester.tap(find.byTooltip('Provider boosts'));
    await tester.pumpAndSettle();
    expect(find.text('Provider Boosts'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('Expand Coverage Area'));
    await tester.pumpAndSettle();
    expect(find.text('Activate provider boost?'), findsOneWidget);
    expect(requests, isNot(contains('/identity/auth/boost/coverage')));
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(requests, isNot(contains('/identity/auth/boost/coverage')));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
