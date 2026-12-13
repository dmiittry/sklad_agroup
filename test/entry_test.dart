import 'dart:convert';
import 'dart:io';

import 'package:agroup_storekeeper/data/controller.dart';
import 'package:agroup_storekeeper/data/store.dart';
import 'package:agroup_storekeeper/ui/part.dart';
import 'package:agroup_storekeeper/ui/theme.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class EntryController extends WarehouseController {
  EntryController(super.store);
  @override
  Future<void> sync({required bool full, bool conditional = false}) async {}
}

Future<EntryController> prepare(Store store) async {
  final c = EntryController(store)
    ..scope = 'entry-test'
    ..session = {
      'expires_at': DateTime.now()
          .add(const Duration(days: 1))
          .toIso8601String(),
    };
  await store.put(c.scope, 'settings', 'sync', {
    'at': DateTime.now().toIso8601String(),
  });
  await store.put(c.scope, 'settings', 'preferences', {'warehouse_id': 5});
  await store.put(c.scope, 'warehouses', '5', {
    'id': 5,
    'name': 'Основной склад',
  });
  await store.put(c.scope, 'units', '1', {
    'id': 1,
    'name': 'Штуки',
    'unit': 'шт',
    'is_active': true,
  });
  await store.put(c.scope, 'parts', '8', {
    'id': 8,
    'name': 'Тормоз',
    'manufacturer': 'Завод',
    'unit_id': 1,
    'comment': 'Размер 25 мм',
    'version': 'v1',
    'barcodes': ['0123'],
  });
  await store.put(c.scope, 'stock', '1', {
    'id': 1,
    'part_id': 8,
    'warehouse_id': 5,
    'container': '',
    'storage_location': '',
    'quality': 'new',
    'physical': '10.000',
    'stock_fingerprint': 'original',
  });
  await c.reload();
  return c;
}

Map<String, dynamic> position() => {
  'warehouse_id': 5,
  'container': '',
  'storage_location': '',
  'quality': 'new',
  'quantity': '3',
  'expected_quantity': '10.000',
  'stock_fingerprint': 'original',
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  for (final entry in [false, true]) {
    testWidgets(
      'blank barcode validates in ${entry ? "entry" : "product edit"}',
      (tester) async {
        final store = Store(NativeDatabase.memory());
        final c = (await tester.runAsync(() => prepare(store)))!;
        await tester.pumpWidget(
          MaterialApp(
            theme: warehouseTheme(),
            home: PartPage(
              c,
              part: {...c.catalog.single, 'barcodes': <String>[]},
              stockEntry: entry,
            ),
          ),
        );
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 70)),
        );
        await tester.pumpAndSettle();
        if (entry) {
          await tester.scrollUntilVisible(
            find.widgetWithText(TextFormField, 'Итоговое количество *'),
            150,
            scrollable: find.byType(Scrollable).first,
          );
          await tester.enterText(
            find.widgetWithText(TextFormField, 'Итоговое количество *'),
            '3',
          );
        }
        expect(tester.state<FormState>(find.byType(Form)).validate(), isTrue);
        expect(find.text('Штрихкод обязателен, до 150 символов'), findsNothing);
        await tester.pumpWidget(const SizedBox());
        c.dispose();
        await store.close();
      },
    );
  }
  test(
    'known barcode queues final amount only and preserves original baseline',
    () async {
      final store = Store(NativeDatabase.memory());
      final c = await prepare(store);
      await c.saveEntry({'barcode': '0123'}, position(), boundPartId: 8);
      final queue = await store.queue(c.scope);
      expect(queue.length, 1);
      expect(queue.single.action, 'operation');
      final payload = jsonDecode(queue.single.payload) as Map;
      expect(payload['kind'], 'balance');
      expect(payload['lines'][0]['quantity'], '3');
      expect(payload['lines'][0]['expected_quantity'], '10.000');
      expect(payload['lines'][0]['stock_fingerprint'], 'original');
      expect(
        () => c.saveEntry({'barcode': '0123'}, position(), boundPartId: 8),
        throwsA(anything),
      );
      c.dispose();
      await store.close();
    },
  );

  test(
    'photo-only card and linked correction survive restart without barcode',
    () async {
      final files = await Directory('.dart_tool/entry-tests')
          .create(recursive: true);
      final database = File(
        '${files.path}/entry-${DateTime.now().microsecondsSinceEpoch}.sqlite3',
      );
      var store = Store(NativeDatabase(database));
      var c = (await prepare(store))..files = files;
      final photo = await File('${files.path}/entry-photo')
          .writeAsBytes([1, 2, 3]);
      await store.put(c.scope, 'drafts', 'entry', {'barcode': ''});
      await c.saveEntry(
        {'barcode': '', 'name': ''},
        {...position(), 'expected_quantity': '0', 'stock_fingerprint': ''},
        photo: photo.path,
      );
      final queued = await store.queue(c.scope);
      expect(queued.map((r) => r.action), ['part', 'operation']);
      expect(c.catalog.first['name'], 'Товар без штрихкода');
      expect(c.catalog.first['barcodes'], isEmpty);
      expect(c.findBarcode(''), isNull);
      expect(
        (jsonDecode(queued.last.payload) as Map)['lines'][0]['part_id'],
        'local:${queued.first.commandId}',
      );
      expect(await File(queued.first.photoPath!).exists(), isTrue);
      expect(await store.row(c.scope, 'drafts', 'entry'), isNull);
      c.dispose();
      await store.close();
      store = Store(NativeDatabase(database));
      c = (await prepare(store))..files = files;
      expect((await store.queue(c.scope)).length, 2);
      expect(
        await File((await store.queue(c.scope)).first.photoPath!).exists(),
        isTrue,
      );
      c.dispose();
      await store.close();
    },
  );

  test(
    'existing part without barcode queues only the final stock amount',
    () async {
      final store = Store(NativeDatabase.memory());
      final c = await prepare(store);
      await c.saveEntry(
        {'barcode': '', 'version': 'v1'},
        position(),
        boundPartId: 8,
      );
      final queue = await store.queue(c.scope);
      expect(queue.single.action, 'operation');
      expect(
        (jsonDecode(queue.single.payload) as Map)['lines'][0]['part_id'],
        8,
      );
      expect(c.catalog.single['barcodes'], ['0123']);
      c.dispose();
      await store.close();
    },
  );

  test(
    'photo on a bound part without barcode precedes its correction',
    () async {
      final store = Store(NativeDatabase.memory());
      final files = await Directory('.dart_tool/entry-tests')
          .create(recursive: true);
      final c = (await prepare(store))..files = files;
      final photo = await File('${files.path}/bound-photo')
          .writeAsBytes([1, 2, 3]);
      await c.saveEntry(
        {'barcode': '', 'version': 'v1'},
        position(),
        boundPartId: 8,
        photo: photo.path,
      );
      final queue = await store.queue(c.scope);
      expect(queue.map((r) => r.action), ['part', 'operation']);
      expect(jsonDecode(queue.first.payload), {
        'id': 8,
        'version': 'v1',
        'barcode': '',
      });
      expect(await File(queue.first.photoPath!).exists(), isTrue);
      expect(c.catalog.single['barcodes'], ['0123']);
      c.dispose();
      await store.close();
    },
  );

  test('binding adds only barcode and no text edits; operation waits for part acknowledgement', () async {
    final store = Store(NativeDatabase.memory());
    final c = await prepare(store);
    await c.saveEntry(
      {'barcode': 'another-code', 'version': 'v1', 'name': 'Must not replace'},
      position(),
      boundPartId: 8,
    );
    final queued = await store.queue(c.scope);
    expect(jsonDecode(queued.first.payload), {
      'id': 8,
      'version': 'v1',
      'barcode': 'another-code',
    });
    await expectLater(
      c.resolvePayload(
        Map<String, dynamic>.from(jsonDecode(queued.last.payload) as Map),
      ),
      throwsA(anything),
    );
    await store.mark(
      queued.first.sequence,
      'done',
      result: {'id': 8, 'version': 'v2'},
    );
    await c.reload();
    final resolved = await c.resolvePayload(
      Map<String, dynamic>.from(jsonDecode(queued.last.payload) as Map),
    );
    expect(resolved['lines'][0]['part_id'], 8);
    c.dispose();
    await store.close();
  });

  testWidgets(
    'entry uses primary warehouse, shows stock and keeps bound fields read only',
    (tester) async {
      final store = Store(NativeDatabase.memory());
      final c = await tester.runAsync(() => prepare(store));
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1;
      await tester.pumpWidget(
        MaterialApp(
          theme: warehouseTheme(),
          home: PartPage(c!, part: c.catalog.single, stockEntry: true),
        ),
      );
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pumpAndSettle();
      expect(find.text('Сканировать товар'), findsOneWidget);
      await tester.tap(find.text('Тормоз'));
      await tester.pumpAndSettle();
      final name = tester.widget<TextField>(
        find.byWidgetPredicate(
          (w) => w is TextField && w.decoration?.labelText == 'Наименование',
        ),
      );
      expect(name.readOnly, isTrue);
      await tester.scrollUntilVisible(
        find.textContaining('В наличии по базе:'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.textContaining('В наличии по базе: 10.000'), findsOneWidget);
      expect(
        tester
            .widget<DropdownButtonFormField<int>>(
              find.byKey(const ValueKey('entry-warehouse:5')),
            )
            .initialValue,
        5,
      );
      await tester.scrollUntilVisible(
        find.text('Сохранить и выйти'),
        150,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('Сохранить и сканировать следующий'), findsOneWidget);
      expect(find.text('Сохранить на устройстве'), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      c.dispose();
      await store.close();
    },
  );
}
