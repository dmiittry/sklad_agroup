import 'dart:io';
import 'dart:ui' as ui;

import 'package:agroup_storekeeper/data/controller.dart';
import 'package:agroup_storekeeper/data/store.dart';
import 'package:agroup_storekeeper/ui/part.dart';
import 'package:agroup_storekeeper/ui/theme.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

Future<WarehouseController> prepare(Store store) async {
  final controller = WarehouseController(store)..scope = 'binding-test';
  for (final row in [
    {
      'id': 8,
      'name': 'Тормоз',
      'article': 'A-10',
      'barcodes': ['OLD-1', 'OLD-2'],
    },
    {'id': 9, 'name': 'Материал', 'article': 'B-10', 'barcodes': <String>[]},
    {'id': 10, 'name': 'Фильтр', 'article': 'C-10', 'barcodes': <String>[]},
  ]) {
    await store.put(controller.scope, 'parts', '${row['id']}', row);
  }
  await store.enqueue(controller.scope, 'pending-code', 'part', {
    'id': 10,
    'barcode': 'PENDING-1',
  });
  await controller.reload();
  return controller;
}

Future<void> loadRenderFonts(WidgetTester tester) async {
  const font = String.fromEnvironment('RENDER_FONT');
  if (font.isEmpty) return;
  final bytes = (await tester.runAsync(() => File(font).readAsBytes()))!;
  await (FontLoader(
    'Roboto',
  )..addFont(Future.value(ByteData.sublistView(bytes)))).load();
  final icons = await rootBundle.load('fonts/MaterialIcons-Regular.otf');
  await (FontLoader('MaterialIcons')..addFont(Future.value(icons))).load();
}

Future<void> capture(WidgetTester tester, GlobalKey key, String name) async {
  if (const String.fromEnvironment('RENDER_FONT').isEmpty) return;
  await tester.runAsync(() async {
    final boundary =
        key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final image = await boundary.toImage(pixelRatio: 2);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    await Directory('artifacts/screenshots').create(recursive: true);
    await File('artifacts/screenshots/$name.png')
        .writeAsBytes(bytes!.buffer.asUint8List());
    image.dispose();
  });
}

Widget screen(
  WarehouseController controller,
  GlobalKey key,
  void Function(Map<String, dynamic>?) selected,
) => RepaintBoundary(
  key: key,
  child: MaterialApp(
    theme: warehouseTheme(),
    home: Scaffold(
      appBar: AppBar(title: const Text('Привязка штрихкода')),
      body: Builder(
        builder: (context) => FilledButton(
          child: const Text('Открыть каталог'),
          onPressed: () async {
            selected(
              await showModalBottomSheet<Map<String, dynamic>>(
                context: context,
                isScrollControlled: true,
                builder: (_) => PartPicker(controller, barcode: 'NEW-1'),
              ),
            );
          },
        ),
      ),
    ),
  ),
);

void main() {
  testWidgets(
    'binding filters include pending codes, mark occupied cards and search barcode',
    (tester) async {
      final store = Store(NativeDatabase.memory());
      final c = (await tester.runAsync(() => prepare(store)))!;
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox());
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        c.dispose();
        await store.close();
      });
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1;
      final key = GlobalKey();
      await loadRenderFonts(tester);
      await tester.pumpWidget(screen(c, key, (_) {}));
      await tester.tap(find.text('Открыть каталог'));
      await tester.pumpAndSettle();
      expect(find.text('Тормоз'), findsOneWidget);
      expect(find.text('Материал'), findsOneWidget);
      expect(find.textContaining('Есть штрихкод: PENDING-1'), findsOneWidget);
      final title = tester.widget<Text>(find.text('Тормоз'));
      expect(title.style?.color, const Color(0xFF237A3B));
      await capture(tester, key, 'barcode-binding-all-compact');
      await tester.tap(find.widgetWithText(ChoiceChip, 'Без штрихкода'));
      await tester.pumpAndSettle();
      expect(find.text('Тормоз'), findsNothing);
      expect(find.text('Фильтр'), findsNothing);
      expect(find.text('Материал'), findsOneWidget);
      await tester.tap(find.widgetWithText(ChoiceChip, 'Со штрихкодом'));
      await tester.pumpAndSettle();
      expect(find.text('Материал'), findsNothing);
      expect(find.text('Тормоз'), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'PENDING-1');
      await tester.pumpAndSettle();
      expect(find.text('Фильтр'), findsOneWidget);
      expect(find.text('Тормоз'), findsNothing);
      await tester.enterText(find.byType(TextField), 'not-found');
      await tester.pumpAndSettle();
      expect(find.text('Запчасти не найдены'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'occupied card needs explicit confirmation; cancellation preserves picker and codes',
    (tester) async {
      final store = Store(NativeDatabase.memory());
      final c = (await tester.runAsync(() => prepare(store)))!;
      addTearDown(() async {
        await tester.pumpWidget(const SizedBox());
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        c.dispose();
        await store.close();
      });
      Map<String, dynamic>? chosen;
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1;
      final key = GlobalKey();
      await loadRenderFonts(tester);
      await tester.pumpWidget(screen(c, key, (part) => chosen = part));
      await tester.tap(find.text('Открыть каталог'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Тормоз'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Текущие коды: OLD-1, OLD-2'), findsOneWidget);
      expect(
        find.textContaining('Существующие штрихкоды сохранятся'),
        findsOneWidget,
      );
      expect(chosen, isNull);
      await capture(tester, key, 'barcode-binding-confirm-compact');
      await tester.tap(find.text('Отмена'));
      await tester.pumpAndSettle();
      expect(find.byType(PartPicker), findsOneWidget);
      expect(chosen, isNull);
      await tester.tap(find.text('Тормоз'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Добавить код'));
      await tester.pumpAndSettle();
      expect(chosen?['id'], 8);
      expect(chosen?['barcodes'], ['OLD-1', 'OLD-2']);
      expect(find.byType(PartPicker), findsNothing);
      final queue = (await tester.runAsync(() => store.queue(c.scope)))!;
      expect(
        queue.length,
        1,
      ); // Выбор сам не записывает команду и не меняет коды.
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('unassigned card binds immediately without confirmation', (
    tester,
  ) async {
    final store = Store(NativeDatabase.memory());
    final c = (await tester.runAsync(() => prepare(store)))!;
    addTearDown(() async {
      await tester.pumpWidget(const SizedBox());
      c.dispose();
      await store.close();
    });
    Map<String, dynamic>? chosen;
    await tester.pumpWidget(screen(c, GlobalKey(), (part) => chosen = part));
    await tester.tap(find.text('Открыть каталог'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Материал'));
    await tester.pumpAndSettle();
    expect(chosen?['id'], 9);
    expect(find.byType(AlertDialog), findsNothing);
    expect(find.byType(PartPicker), findsNothing);
  });
}
