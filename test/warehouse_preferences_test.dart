import 'package:agroup_storekeeper/data/controller.dart';
import 'package:agroup_storekeeper/data/store.dart';
import 'package:agroup_storekeeper/main.dart';
import 'package:agroup_storekeeper/ui/operation.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const warehouses = [
  {'id': 1, 'name': 'Первый склад'},
  {'id': 2, 'name': 'Основной склад'},
];

Future<WarehouseController> prepare(Store store) async {
  final c = WarehouseController(store)
    ..scope = 'account-a'
    ..session = {
      'profile': {'name': 'Кладовщик', 'username': 'test'},
      'expires_at': DateTime.now()
          .add(const Duration(days: 1))
          .toIso8601String(),
    };
  for (final warehouse in warehouses) {
    await store.put(c.scope, 'warehouses', '${warehouse['id']}', warehouse);
  }
  await c.reload();
  await c.setPrimaryWarehouse(2);
  return c;
}

Future<void> settleDatabase(WidgetTester tester) async {
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 50)),
  );
  await tester.pumpAndSettle();
}

void main() {
  test('offline preference survives controller restart, refresh and account changes', () async {
    final store = Store(NativeDatabase.memory());
    final first = await prepare(store);
    expect(first.online, isFalse);
    first.dispose();
    final resumed = WarehouseController(store)..scope = 'account-a';
    await resumed.reload();
    expect(resumed.defaultWarehouseId, 2);
    await store.replaceSnapshot(resumed.scope, {
      'warehouses': warehouses,
    }, '2026-10-06T00:00:00Z');
    await resumed.reload();
    expect(resumed.defaultWarehouseId, 2);
    resumed.scope = 'account-b';
    await store.put(resumed.scope, 'warehouses', '1', warehouses.first);
    await resumed.reload();
    expect(resumed.primaryWarehouseId, isNull);
    expect(resumed.defaultWarehouseId, 1);
    resumed.scope = 'account-a';
    await resumed.reload();
    expect(resumed.defaultWarehouseId, 2);
    await resumed.setPrimaryWarehouse(null);
    await resumed.reload();
    expect(resumed.defaultWarehouseId, 1);
    resumed.dispose();
    await store.close();
  });

  test(
    'missing primary warehouse never silently switches to another warehouse',
    () async {
      final store = Store(NativeDatabase.memory());
      final c = await prepare(store);
      await store.remove(c.scope, 'warehouses', '2');
      await c.reload();
      expect(c.primaryWarehouseId, 2);
      expect(c.defaultWarehouseId, isNull);
      await expectLater(c.setPrimaryWarehouse(999), throwsException);
      await store.put(c.scope, 'warehouses', '2', warehouses.last);
      await c.reload();
      expect(c.defaultWarehouseId, 2);
      c.dispose();
      await store.close();
    },
  );

  for (final kind in ['receipt', 'issue', 'inventory']) {
    testWidgets(
      '$kind uses primary warehouse for new documents and retains the draft warehouse',
      (tester) async {
        final store = Store(NativeDatabase.memory());
        final c = (await tester.runAsync(() => prepare(store)))!;
        await tester.pumpWidget(MaterialApp(home: OperationPage(c, kind)));
        await settleDatabase(tester);
        expect(
          tester
              .state<FormFieldState<int>>(
                find.byKey(const ValueKey('operation-warehouse-2')),
              )
              .value,
          2,
        );
        await tester.pumpWidget(const SizedBox());
        await tester.runAsync(
          () => store.put(c.scope, 'drafts', kind, {
            'warehouse_id': 1,
            'repair_request_id': null,
            'comment': 'Начатый документ',
            'occurred_at': '2026-10-05T00:00:00Z',
            'lines': <Map<String, dynamic>>[],
          }),
        );
        await tester.pumpWidget(MaterialApp(home: OperationPage(c, kind)));
        await settleDatabase(tester);
        expect(
          tester
              .state<FormFieldState<int>>(
                find.byKey(const ValueKey('operation-warehouse-1')),
              )
              .value,
          1,
        );
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
        c.dispose();
        await tester.runAsync(store.close);
      },
    );
  }

  testWidgets(
    'settings allow selecting primary warehouse offline on a compact phone',
    (tester) async {
      final store = Store(NativeDatabase.memory());
      final c = (await tester.runAsync(() => prepare(store)))!;
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(WarehouseApp(c));
      await tester.tap(find.text('Настройки'));
      await tester.pumpAndSettle();
      final field = find.byKey(const ValueKey('primary-warehouse-account-a-2'));
      await tester.scrollUntilVisible(
        field,
        180,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await Scrollable.ensureVisible(tester.element(field), alignment: 0.4);
      await tester.pumpAndSettle();
      await tester.tap(field);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Первый склад').last);
      await settleDatabase(tester);
      expect(c.defaultWarehouseId, 1);
      expect(
        (await tester.runAsync(
          () => store.row(c.scope, 'settings', 'preferences'),
        ))!['warehouse_id'],
        1,
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      c.dispose();
      await tester.runAsync(store.close);
    },
  );

  testWidgets(
    'issue reset clears only the current draft, resets visible dropdowns and survives reopening',
    (tester) async {
      final store = Store(NativeDatabase.memory());
      final c = (await tester.runAsync(() => prepare(store)))!;
      final old = {
        'kind': 'issue',
        'warehouse_id': 1,
        'repair_request_id': 7,
        'comment': 'Получатель',
        'occurred_at': '2026-10-05T00:00:00Z',
        'lines': [
          {
            'part_id': 1,
            'quantity': '3',
            'container': 'А',
            'storage_location': '1',
            'quality': 'new',
          },
        ],
      };
      await tester.runAsync(() async {
        await store.put(c.scope, 'drafts', 'issue', old);
        await store.put(c.scope, 'drafts', 'receipt', {
          'marker': 'other draft',
        });
        await store.enqueue(c.scope, 'saved-issue', 'operation', old);
        await c.reload();
      });
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(MaterialApp(home: OperationPage(c, 'issue')));
      await settleDatabase(tester);
      final search = find.byKey(const ValueKey('operation-position-search'));
      await tester.scrollUntilVisible(
        search,
        180,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.enterText(search, 'Болт');
      await tester.tap(find.byKey(const ValueKey('issue-reset')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Отмена'));
      await tester.pumpAndSettle();
      expect(
        (await tester.runAsync(
          () => store.row(c.scope, 'drafts', 'issue'),
        ))!['comment'],
        'Получатель',
      );
      await tester.tap(find.byKey(const ValueKey('issue-reset')));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Сбросить'));
      await settleDatabase(tester);
      final fresh = (await tester.runAsync(
        () => store.row(c.scope, 'drafts', 'issue'),
      ))!;
      expect(fresh['warehouse_id'], 2);
      expect(fresh['repair_request_id'], isNull);
      expect(fresh['comment'], '');
      expect(fresh['lines'], isEmpty);
      expect(fresh['occurred_at'], isNot(old['occurred_at']));
      expect(
        (await tester.runAsync(() => store.queue(c.scope)))!.single.payload,
        isNotEmpty,
      );
      expect(
        (await tester.runAsync(
          () => store.row(c.scope, 'drafts', 'receipt'),
        ))!['marker'],
        'other draft',
      );
      await tester.scrollUntilVisible(
        search,
        180,
        scrollable: find.byType(Scrollable).first,
      );
      expect(tester.widget<TextField>(search).controller!.text, '');
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('operation-warehouse-2')),
        -180,
        scrollable: find.byType(Scrollable).first,
      );
      expect(
        tester
            .state<FormFieldState<int>>(
              find.byKey(const ValueKey('operation-warehouse-2')),
            )
            .value,
        2,
      );
      expect(
        tester
            .state<FormFieldState<int>>(
              find.byKey(const ValueKey('operation-repair-null')),
            )
            .value,
        isNull,
      );
      expect(
        tester
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, 'Сохранить документ · 0 поз.'),
            )
            .onPressed,
        isNull,
      );
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(MaterialApp(home: OperationPage(c, 'issue')));
      await settleDatabase(tester);
      expect(
        tester
            .state<FormFieldState<int>>(
              find.byKey(const ValueKey('operation-warehouse-2')),
            )
            .value,
        2,
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      c.dispose();
      await tester.runAsync(store.close);
    },
  );
}
