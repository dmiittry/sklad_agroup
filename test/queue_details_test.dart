import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:agroup_storekeeper/data/controller.dart';
import 'package:agroup_storekeeper/data/store.dart';
import 'package:agroup_storekeeper/main.dart';
import 'package:agroup_storekeeper/ui/theme.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

class QueueController extends WarehouseController {
  QueueController(super.store);
  @override
  Future<void> sync({required bool full, bool conditional = false}) async {}
}

Future<QueueController> prepareQueue(Store store) async {
  final c = QueueController(store)
    ..scope = 'queue-test'
    ..session = {
      'expires_at': DateTime.now()
          .add(const Duration(days: 1))
          .toIso8601String(),
      'profile': {'name': 'Иван Кладовщик'},
    };
  await store.put(c.scope, 'warehouses', '1', {
    'id': 1,
    'name': 'Основной склад',
  });
  await store.put(c.scope, 'units', '1', {'id': 1, 'unit': 'шт'});
  await c.reload();
  return c;
}

Future<void> capture(WidgetTester tester, String name) async {
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(const ValueKey('capture')),
  );
  await tester.runAsync(() async {
    final image = await boundary.toImage(pixelRatio: 1);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    final file = File('artifacts/screenshots/$name.png');
    await file.parent.create(recursive: true);
    await file.writeAsBytes(bytes!.buffer.asUint8List());
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    const font = String.fromEnvironment('RENDER_FONT');
    if (font.isEmpty) return;
    final bytes = await File(font).readAsBytes();
    await (FontLoader(
      'Roboto',
    )..addFont(Future.value(ByteData.sublistView(bytes)))).load();
    final icons = await rootBundle.load('fonts/MaterialIcons-Regular.otf');
    await (FontLoader('MaterialIcons')..addFont(Future.value(icons))).load();
  });
  testWidgets(
    'journal and correction identify the product, quantity, location and failed dependency',
    (tester) async {
      final store = Store(NativeDatabase.memory());
      final c = (await tester.runAsync(() => prepareQueue(store)))!;
      addTearDown(() async {
        c.dispose();
        await store.close();
      });
      await tester.runAsync(() async {
        await store.enqueue(c.scope, 'card', 'part', {
          'barcode': '4600012345',
          'name': 'Тормоз',
          'manufacturer': 'Завод',
          'unit_id': 1,
        });
        await store.enqueue(c.scope, 'document', 'operation', {
          'kind': 'balance',
          'warehouse_id': 1,
          'lines': [
            {
              'part_id': 'local:card',
              'quantity': '5',
              'expected_quantity': '10',
              'container': 'К-1',
              'storage_location': 'А-2',
              'quality': 'new',
            },
          ],
        });
        final rows = await store.queue(c.scope);
        await store.mark(
          rows.first.sequence,
          'error',
          error: 'Штрихкод занят другим товаром',
        );
        await store.mark(
          rows.last.sequence,
          'waiting',
          error: 'Сначала отправьте связанную карточку товара.',
        );
        await c.reload();
      });
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        RepaintBoundary(key: const ValueKey('capture'), child: WarehouseApp(c)),
      );
      await tester.tap(find.text('Журнал'));
      await tester.pumpAndSettle();
      expect(find.text('Тормоз'), findsWidgets);
      expect(find.text('Штрихкод: 4600012345'), findsWidgets);
      expect(find.text('Склад: Основной склад'), findsOneWidget);
      expect(find.text('Итоговое количество: 5 шт'), findsOneWidget);
      expect(find.text('Контейнер: К-1 · Место: А-2'), findsOneWidget);
      expect(find.text('Штрихкод занят другим товаром'), findsWidgets);
      await capture(tester, 'queue-details');
      await tester.scrollUntilVisible(
        find.text('Исправить').first,
        120,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await Scrollable.ensureVisible(
        tester.element(find.text('Исправить').first),
        alignment: 0.4,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Исправить').first);
      await tester.pumpAndSettle();
      expect(find.text('Проверить документ'), findsOneWidget);
      expect(find.text('Связанный товар: Тормоз'), findsOneWidget);
      expect(find.text('Проверенное итоговое количество'), findsOneWidget);
      await capture(tester, 'queue-correction');
      await tester.tap(find.text('Открыть связанную карточку'));
      await tester.pumpAndSettle();
      expect(find.text('Исправить карточку товара'), findsOneWidget);
      expect(find.widgetWithText(TextFormField, 'Тормоз'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'correcting a binding allows blank barcode and preserves existing fields',
    (tester) async {
      final store = Store(NativeDatabase.memory());
      final c = (await tester.runAsync(() => prepareQueue(store)))!;
      addTearDown(() async {
        c.dispose();
        await store.close();
      });
      await tester.runAsync(() async {
        await store.put(c.scope, 'parts', '4', {
          'id': 4,
          'name': 'Фильтр',
          'comment': 'Размер 20 мм',
          'manufacturer': 'Завод',
          'barcodes': ['existing'],
          'version': '2026-10-06T00:00:00Z',
        });
        await store.enqueue(c.scope, 'binding', 'part', {
          'id': 4,
          'barcode': 'wrong',
          'version': '2026-10-06T00:00:00Z',
        });
        await c.reload();
      });
      final old = c.outbox.single;
      final body = Map<String, dynamic>.from(jsonDecode(old.payload) as Map);
      await tester.pumpWidget(
        MaterialApp(
          theme: warehouseTheme(),
          home: QueuePartEditor(c, old, body),
        ),
      );
      await tester.enterText(find.widgetWithText(TextFormField, 'wrong'), '');
      await tester.scrollUntilVisible(
        find.text('Сохранить исправление и отправить'),
        150,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Сохранить исправление и отправить'));
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 70));
      });
      await tester.pumpAndSettle();
      final edited = jsonDecode(c.outbox.single.payload) as Map;
      expect(edited['barcode'], '');
      expect(c.catalog.single['barcodes'], ['existing']);
      expect(edited.containsKey('name'), isFalse);
      expect(edited.containsKey('comment'), isFalse);
      expect(c.queueAliases[old.commandId], c.outbox.single.commandId);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'auto-updated stock does not silently rebase a confirmed recount',
    (tester) async {
      final store = Store(NativeDatabase.memory());
      final c = (await tester.runAsync(() => prepareQueue(store)))!;
      addTearDown(() async {
        c.dispose();
        await store.close();
      });
      await tester.runAsync(() async {
        await store.put(c.scope, 'parts', '4', {
          'id': 4,
          'name': 'Тормоз',
          'unit_id': 1,
          'barcodes': ['4601'],
        });
        await store.put(c.scope, 'stock', '1', {
          'id': 1,
          'warehouse_id': 1,
          'part_id': 4,
          'container': '',
          'storage_location': '',
          'quality': 'new',
          'stock_fingerprint': 'v1',
          'physical': '10',
        });
        await store.enqueue(c.scope, 'recount', 'operation', {
          'kind': 'balance',
          'warehouse_id': 1,
          'lines': [
            {
              'part_id': 4,
              'quantity': '5',
              'container': '',
              'storage_location': '',
              'quality': 'new',
              'stock_fingerprint': 'v1',
            },
          ],
        });
        await c.reload();
      });
      final row = c.outbox.single;
      await tester.pumpWidget(
        MaterialApp(
          theme: warehouseTheme(),
          home: QueueOperationEditor(c, row),
        ),
      );
      await tester.ensureVisible(find.byType(CheckboxListTile));
      await tester.tap(find.byType(CheckboxListTile));
      await tester.pump();
      await tester.runAsync(() async {
        await store.put(c.scope, 'stock', '1', {
          ...c.rows('stock').single,
          'stock_fingerprint': 'v2',
          'physical': '20',
        });
        await c.reload();
      });
      await tester.pump();
      await tester.ensureVisible(find.text('Сохранить проверенный документ'));
      await tester.tap(find.text('Сохранить проверенный документ'));
      await tester.pump();
      expect(find.textContaining('Остатки обновились'), findsOneWidget);
      expect(c.outbox.single.commandId, row.commandId);
      expect(find.widgetWithText(TextField, '5'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );
}
