import 'package:agroup_storekeeper/data/controller.dart';
import 'package:agroup_storekeeper/data/store.dart';
import 'package:agroup_storekeeper/ui/operation.dart';
import 'package:agroup_storekeeper/main.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class PageController extends WarehouseController {
  PageController(super.store);
  final refreshes = <String>[];
  @override
  Future<void> sync({required bool full, bool conditional = false}) async {
    refreshes.add(full ? 'full' : 'outbox');
  }

  @override
  Future<bool> refreshOperation(String kind, int warehouse) async {
    refreshes.add('$kind:$warehouse');
    notice = 'Данные обновлены';
    notifyListeners();
    return true;
  }
}

void main() {
  testWidgets(
    'catalog upward swipe updates the full database even with an empty list',
    (tester) async {
      final store = Store(NativeDatabase.memory());
      final c = PageController(store)
        ..session = {
          'profile': {'name': 'Кладовщик'},
          'expires_at': DateTime.now()
              .add(const Duration(days: 1))
              .toIso8601String(),
        };
      await tester.pumpWidget(WarehouseApp(c));
      await tester.tap(find.text('Каталог'));
      await tester.pumpAndSettle();
      await tester.drag(find.byType(ListView), const Offset(0, -160));
      await tester.pumpAndSettle();
      expect(c.refreshes, ['full']);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      c.dispose();
      await store.close();
    },
  );
  for (final kind in ['receipt', 'issue', 'inventory']) {
    testWidgets(
      '$kind searches names offline and preserves original draft indexes and counts',
      (tester) async {
        final store = Store(NativeDatabase.memory());
        final c = PageController(store)..scope = 'operation-ui';
        await tester.runAsync(() async {
          for (final part in [
            {'id': 1, 'name': 'Масло моторное'},
            {'id': 2, 'name': 'Болт'},
          ]) {
            await store.put(c.scope, 'parts', '${part['id']}', part);
          }
          await store.put(c.scope, 'warehouses', '5', {
            'id': 5,
            'name': 'Склад',
          });
          for (final id in [1, 2]) {
            final row = {
              'id': id,
              'part_id': id,
              'warehouse_id': 5,
              'quantity': '10',
              'available': '10',
              'physical': '10',
              'remaining': '10',
              'container': 'А',
              'storage_location': '$id',
              'quality': 'new',
            };
            await store.put(c.scope, 'stock', '$id', row);
            await store.put(c.scope, 'purchases', '$id', {
              ...row,
              'request': 'Заявка $id',
            });
          }
          await store.put(c.scope, 'drafts', kind, {
            'warehouse_id': 5,
            'repair_request_id': null,
            'comment': 'Черновик',
            'occurred_at': '2026-10-06T00:00:00Z',
            'lines': [
              for (final id in [1, 2])
                {
                  'part_id': id,
                  'purchase_line_id': id,
                  'quantity': '$id',
                  'container': 'А',
                  'storage_location': '$id',
                  'quality': 'new',
                  'stock_fingerprint': 'captured-$id',
                },
            ],
          });
          await c.reload();
        });
        tester.view.physicalSize = const Size(412, 915);
        tester.view.devicePixelRatio = 1;
        await tester.pumpWidget(MaterialApp(home: OperationPage(c, kind)));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pumpAndSettle();
        final search = find.byKey(const ValueKey('operation-position-search'));
        await tester.scrollUntilVisible(
          search,
          200,
          scrollable: find.byType(Scrollable).first,
        );
        await tester.enterText(search, 'БОЛТ');
        await tester.pumpAndSettle();
        expect(find.text('Масло моторное'), findsNothing);
        expect(find.text('Болт'), findsWidgets);
        await tester.tap(find.text('Обновить'));
        await tester.pumpAndSettle();
        expect(c.refreshes, ['$kind:5']);
        expect(tester.widget<TextField>(search).controller!.text, 'БОЛТ');
        final before = await tester.runAsync(
          () => store.row(c.scope, 'drafts', kind),
        );
        expect((before!['lines'] as List).length, 2);
        // Удаляем вторую исходную строку, когда поиск скрыл первую.
        await tester.ensureVisible(find.byIcon(Icons.close));
        await tester.tap(find.byIcon(Icons.close));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)),
        );
        await tester.pumpAndSettle();
        final after = await tester.runAsync(
          () => store.row(c.scope, 'drafts', kind),
        );
        final remaining = (after!['lines'] as List).single as Map;
        expect(remaining['part_id'], 1);
        expect(remaining['quantity'], '1');
        expect(remaining['stock_fingerprint'], 'captured-1');
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
        c.dispose();
        await tester.runAsync(store.close);
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      },
    );
  }
}
