import 'package:agroup_storekeeper/data/controller.dart';
import 'package:agroup_storekeeper/data/store.dart';
import 'package:agroup_storekeeper/ui/operation.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  for (final selected in <int?>[null, 7]) {
    testWidgets(
      'completed repair cannot be chosen; existing draft $selected keeps its link',
      (tester) async {
        final store = Store(NativeDatabase.memory());
        final c = WarehouseController(store)..scope = 'repair-status';
        await tester.runAsync(() async {
          await store.put(c.scope, 'warehouses', '1', {
            'id': 1,
            'name': 'Склад',
          });
          for (final row in [
            {
              'id': 7,
              'work_id': 17,
              'work_name': 'Завершённая работа',
              'work_status': 'completed',
            },
            {
              'id': 8,
              'work_id': 18,
              'work_name': 'Работа в процессе',
              'work_status': 'in_progress',
            },
          ]) {
            await store.put(c.scope, 'repairs', '${row['id']}', row);
          }
          await store.put(c.scope, 'drafts', 'issue', {
            'warehouse_id': 1,
            'repair_request_id': selected,
            'comment': 'Выдано до завершения ремонта',
            'occurred_at': DateTime.now().toUtc().toIso8601String(),
            'lines': <Map<String, dynamic>>[],
          });
          await store.enqueue(c.scope, 'preserved-command', 'part', {
            'barcode': '123',
          });
          await c.reload();
        });
        tester.view.physicalSize = const Size(360, 640);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        await tester.pumpWidget(MaterialApp(home: OperationPage(c, 'issue')));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pumpAndSettle();
        final field = find.byKey(ValueKey('operation-repair-$selected'));
        final dropdown = tester.widget<DropdownButton<int>>(
          find.descendant(
            of: field,
            matching: find.byType(DropdownButton<int>),
          ),
        );
        expect(
          dropdown.items!
              .where((item) => item.enabled)
              .map((item) => item.value),
          [8],
        );
        expect(dropdown.value, selected);
        if (selected != null) {
          expect(
            dropdown.items!
                .singleWhere((item) => item.value == selected)
                .enabled,
            isFalse,
          );
          expect(
            find.textContaining('Связь начатой выдачи сохранена'),
            findsOneWidget,
          );
          await tester.ensureVisible(find.byTooltip('Убрать ремонтную работу'));
          await tester.tap(find.byTooltip('Убрать ремонтную работу'));
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 50)),
          );
          await tester.pumpAndSettle();
          final saved = await tester.runAsync(
            () => store.row(c.scope, 'drafts', 'issue'),
          );
          expect(saved!['repair_request_id'], isNull);
          expect(saved['comment'], 'Выдано до завершения ремонта');
          expect(c.outbox.single.commandId, 'preserved-command');
        }
        await tester.pumpWidget(const SizedBox.shrink());
        c.dispose();
        await tester.runAsync(store.close);
      },
    );
  }

  testWidgets(
    'choosing a cached repair displays readable parts offline without adding issue lines',
    (tester) async {
      final store = Store(NativeDatabase.memory());
      final c = WarehouseController(store)..scope = 'repair-ui';
      await tester.runAsync(() async {
        await store.put(c.scope, 'warehouses', '1', {'id': 1, 'name': 'Склад'});
        await store.put(c.scope, 'repairs', '7', {
          'id': 7,
          'name': 'AG-REM-000007 — Автомобиль',
          'work_id': 19,
          'work_name': 'AG-WORK-R000007 — Автомобиль',
          'comment': 'Плановый ремонт двигателя',
          'lines': [
            {
              'part_id': 2,
              'name': 'Фильтр масляный',
              'quantity': '2.000',
              'unit': 'шт',
              'comment': 'Выдать со стеллажа А',
              'source': 'catalog',
            },
            {
              'part_id': null,
              'name': 'Прокладка',
              'quantity': '1 комплект',
              'unit': '',
              'comment': 'Уточнить артикул',
              'source': 'requested',
            },
          ],
        });
        await c.reload();
      });
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(MaterialApp(home: OperationPage(c, 'issue')));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pumpAndSettle();
      expect(find.byType(RepairRequestSummary), findsNothing);
      await tester.tap(find.byKey(const ValueKey('operation-repair-null')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('AG-WORK-R000007 — Автомобиль').last);
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.byType(RepairRequestSummary),
        160,
        scrollable: find.byType(Scrollable).first,
      );
      final summary = tester.widget<RepairRequestSummary>(
        find.byType(RepairRequestSummary),
      );
      expect(summary.request!['id'], 7);
      expect(summary.request!['work_id'], 19);
      for (final text in [
        '1. Фильтр масляный',
        'Количество: 2.000 шт',
        'Выдать со стеллажа А',
        '2. Прокладка',
        'Количество: 1 комплект',
        'Уточнить артикул',
        'Плановый ремонт двигателя',
      ]) {
        expect(
          find.byWidgetPredicate((w) => w is SelectableText && w.data == text),
          findsOneWidget,
        );
      }
      final draft = (await tester.runAsync(
        () => store.row(c.scope, 'drafts', 'issue'),
      ))!;
      expect(draft['repair_request_id'], 7);
      expect(draft['lines'], isEmpty);
      expect(c.online, isFalse);
      expect((await tester.runAsync(() => store.queue(c.scope)))!, isEmpty);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(MaterialApp(home: OperationPage(c, 'issue')));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.byType(RepairRequestSummary),
        160,
        scrollable: find.byType(Scrollable).first,
      );
      expect(
        tester
            .widget<RepairRequestSummary>(find.byType(RepairRequestSummary))
            .request!['id'],
        7,
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      c.dispose();
      await tester.runAsync(store.close);
    },
  );

  for (final request in <Map<String, dynamic>?>[
    null,
    {'name': 'Старый снимок'},
    {'name': 'Заявка', 'lines': []},
  ]) {
    testWidgets(
      'summary distinguishes missing data from an empty repair: $request',
      (tester) async {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(child: RepairRequestSummary(request)),
            ),
          ),
        );
        if (request?['lines'] == null) {
          expect(
            find.textContaining('Состав заявки ещё не загружен'),
            findsOneWidget,
          );
        } else {
          expect(
            find.text('В заявке пока не указаны запчасти.'),
            findsOneWidget,
          );
        }
        expect(tester.takeException(), isNull);
      },
    );
  }
}
