import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider_app/screens/provider_jobs_screen.dart';
import 'package:shared_core/shared_core.dart';

Job job(String title, JobStatus status) => Job(
      id: title,
      customerId: 'customer',
      title: title,
      description: 'Service details',
      category: 'Home Repair',
      status: status,
      createdAt: DateTime(2026, 12, 19),
    );

void main() {
  testWidgets(
      'provider work filters include disputes and keep history separate',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
        home: ProviderJobsScreen(
            loadJobs: () async => [
                  job('Repair in progress', JobStatus.inProgress),
                  job('Disputed repair', JobStatus.disputed),
                  job('Finished repair', JobStatus.completed),
                  job('Cancelled repair', JobStatus.cancelled),
                ])));
    await tester.pumpAndSettle();
    expect(find.text('Repair in progress'), findsOneWidget);
    expect(find.text('Disputed repair'), findsOneWidget);
    expect(find.text('Finished repair'), findsNothing);
    await tester.tap(find.text('Completed'));
    await tester.pumpAndSettle();
    expect(find.text('Finished repair'), findsOneWidget);
    expect(find.text('Repair in progress'), findsNothing);
    await tester.tap(find.text('Cancelled'));
    await tester.pumpAndSettle();
    expect(find.text('Cancelled repair'), findsOneWidget);
    expect(find.text('Finished repair'), findsNothing);
  });

  testWidgets('failed job load shows retry and recovers', (tester) async {
    var attempts = 0;
    await tester
        .pumpWidget(MaterialApp(home: ProviderJobsScreen(loadJobs: () async {
      if (attempts++ == 0) throw StateError('Offline');
      return [job('Recovered job', JobStatus.accepted)];
    })));
    await tester.pumpAndSettle();
    expect(
        find.text('Could not load your jobs. Please retry.'), findsOneWidget);
    await tester.tap(find.text('Retry'));
    await tester.pumpAndSettle();
    expect(find.text('Recovered job'), findsOneWidget);
    expect(find.text('Could not load your jobs. Please retry.'), findsNothing);
  });

  testWidgets('work remains usable on a narrow screen with enlarged text',
      (tester) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(MaterialApp(
        builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: const TextScaler.linear(1.6)),
            child: child!),
        home: ProviderJobsScreen(
            loadJobs: () async => [
                  job('A long service request requiring electrical maintenance',
                      JobStatus.accepted),
                ])));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('Completed'));
    await tester.pumpAndSettle();
    expect(find.text('No completed jobs yet'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('leaving jobs during a refresh does not update disposed state',
      (tester) async {
    final pending = Completer<List<Job>>();
    await tester.pumpWidget(
        MaterialApp(home: ProviderJobsScreen(loadJobs: () => pending.future)));
    await tester.pumpWidget(const SizedBox.shrink());
    pending.complete([]);
    await tester.pump();
    expect(tester.takeException(), isNull);
  });
}
