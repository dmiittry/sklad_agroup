// Рендер настоящих Flutter-экранов с учебными данными, без Android PixelCopy.
import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:agroup_storekeeper/data/controller.dart';
import 'package:agroup_storekeeper/data/store.dart';
import 'package:agroup_storekeeper/main.dart';
import 'package:agroup_storekeeper/ui/part.dart';
import 'package:agroup_storekeeper/ui/operation.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

class RenderController extends WarehouseController {
  RenderController(super.store);
  void repaint() => notifyListeners();
}

void main() {
  testWidgets('render warehouse screens at phone size', (tester) async {
    const imagePickerChannel = MethodChannel('plugins.flutter.io/image_picker');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(imagePickerChannel, (_) async => null);
    addTearDown(
      () => messenger.setMockMethodCallHandler(imagePickerChannel, null),
    );
    final font = const String.fromEnvironment('RENDER_FONT');
    expect(
      font,
      isNotEmpty,
      reason: 'Укажите путь к Roboto-Regular.ttf через RENDER_FONT',
    );
    final bytes = (await tester.runAsync(() => File(font).readAsBytes()))!;
    await (FontLoader(
      'Roboto',
    )..addFont(Future.value(ByteData.sublistView(bytes)))).load();
    final icons = (await tester.runAsync(
      () => rootBundle.load('fonts/MaterialIcons-Regular.otf'),
    ))!;
    await (FontLoader('MaterialIcons')..addFont(Future.value(icons))).load();
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1;
    final c = RenderController(Store(NativeDatabase.memory()));
    final key = GlobalKey();
    await tester.pumpWidget(RepaintBoundary(key: key, child: WarehouseApp(c)));
    await tester.pumpAndSettle();
    Future<void> capture(String name) async {
      await tester.pumpAndSettle();
      await tester.runAsync(() async {
        final boundary =
            key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        final image = await boundary.toImage(pixelRatio: 2);
        final png = await image.toByteData(format: ui.ImageByteFormat.png);
        await Directory('artifacts/screenshots').create(recursive: true);
        await File('artifacts/screenshots/$name.png')
            .writeAsBytes(png!.buffer.asUint8List());
        image.dispose();
      });
      expect(tester.takeException(), isNull);
    }

    await capture('login');
    c.scope = 'render-only';
    c.session = {
      'profile': {'name': 'Иван Петров', 'username': 'kladovщик', 'user_id': 1},
      'expires_at': DateTime.now()
          .add(const Duration(days: 1))
          .toUtc()
          .toIso8601String(),
    };
    c.data = {
      'parts': [
        {
          'id': 1,
          'name': 'Фильтр масляный',
          'manufacturer': 'Sakura',
          'comment': 'Для планового обслуживания',
          'barcodes': ['4600000000001'],
          'unit_id': 1,
          'version': 'render',
          'created_at': '2026-10-05T00:00:00Z',
        },
        {
          'id': 2,
          'name': 'Масло моторное 10W-40',
          'manufacturer': '',
          'comment': 'Канистра 20 литров',
          'barcodes': ['4600000000002'],
          'unit_id': 2,
          'version': 'render',
          'created_at': '2026-10-06T00:00:00Z',
        },
      ],
      'units': [
        {'id': 1, 'unit': 'шт', 'name': 'Штуки'},
        {'id': 2, 'unit': 'л', 'name': 'Литры'},
      ],
      'warehouses': [
        {'id': 1, 'name': 'Основной склад'},
      ],
      'stock': [
        {
          'id': 1,
          'part_id': 1,
          'warehouse_id': 1,
          'quantity': '12',
          'available': '10',
          'physical': '12',
          'stock_fingerprint': 'render-only-fingerprint',
          'container': 'К-1',
          'storage_location': 'Стеллаж А · полка 2',
          'quality': 'new',
        },
      ],
      'purchases': [
        {
          'id': 1,
          'part_id': 1,
          'warehouse_id': 1,
          'request': 'AG-PUR-000001',
          'purchased': '10',
          'received': '5',
          'pending': '0',
          'receipt_status_label': 'Частично принято',
          'remaining': '5',
          'quality': 'new',
        },
      ],
      'operations': [],
      'repairs': [
        {
          'id': 7,
          'name': 'AG-REM-000007 — КамАЗ',
          'work_id': 19,
          'work_name': 'AG-WORK-R000007 — КамАЗ',
          'comment': 'Плановое обслуживание двигателя',
          'lines': [
            {
              'name': 'Фильтр масляный',
              'quantity': '2.000',
              'unit': 'шт',
              'comment': 'Выдать со стеллажа А',
              'source': 'catalog',
            },
            {
              'name': 'Прокладка',
              'quantity': '1 комплект',
              'unit': '',
              'comment': 'Уточнить артикул',
              'source': 'requested',
            },
          ],
        },
      ],
      'locations': [],
    };
    c.notice = 'Нет связи. Данные сохраняются на устройстве.';
    c.lastSync = DateTime.now().toUtc().toIso8601String();
    await tester.pumpWidget(RepaintBoundary(key: key, child: WarehouseApp(c)));
    await capture('home');
    tester.view.physicalSize = const Size(360, 640);
    await capture('home-compact');
    tester.view.physicalSize = const Size(412, 915);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Каталог'));
    await capture('catalog');
    await tester.tap(find.text('Настройки'));
    await capture('settings');
    tester.view.physicalSize = const Size(360, 640);
    await capture('settings-primary-warehouse-compact');
    tester.view.physicalSize = const Size(412, 915);
    final navigator = tester.state<NavigatorState>(find.byType(Navigator));
    unawaited(
      navigator.push<void>(
        MaterialPageRoute(
          builder: (_) => PartPage(c, barcode: '4600000000003'),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final cardScroll = find
        .descendant(
          of: find.byType(PartPage),
          matching: find.byType(Scrollable),
        )
        .first;
    await tester.scrollUntilVisible(
      find.text('Сохранить и выйти'),
      250,
      scrollable: cardScroll,
    );
    await capture('part-create-actions');
    tester.view.physicalSize = const Size(360, 640);
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Сохранить и выйти'),
      150,
      scrollable: cardScroll,
    );
    await capture('part-create-actions-compact');
    navigator.pop();
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      await c.store.put(c.scope, 'drafts', 'entry', {
        ...c.data['parts']!.first,
        'barcode': '4600000000001',
        'entry_part_id': 1,
        'warehouse_id': 1,
        'container': 'К-1',
        'storage_location': 'Стеллаж А · полка 2',
        'quality': 'new',
        'quantity': '9',
        'baseline': c.data['stock']!.first,
      });
    });
    unawaited(
      navigator.push<void>(
        MaterialPageRoute(builder: (_) => PartPage(c, stockEntry: true)),
      ),
    );
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pumpAndSettle();
    await capture('entry-scan-compact');
    final entryScroll = find
        .descendant(
          of: find.byType(PartPage),
          matching: find.byType(Scrollable),
        )
        .first;
    await tester.scrollUntilVisible(
      find.widgetWithText(TextFormField, 'Артикул'),
      150,
      scrollable: entryScroll,
    );
    await tester.enterText(
      find.widgetWithText(TextFormField, 'Артикул'),
      'ART-2026-42',
    );
    await capture('entry-article-compact');
    await tester.scrollUntilVisible(
      find.textContaining('В наличии по базе:'),
      200,
      scrollable: entryScroll,
    );
    await capture('entry-stock-compact');
    await tester.scrollUntilVisible(
      find.text('Сохранить и выйти'),
      150,
      scrollable: entryScroll,
    );
    await capture('entry-save-compact');
    await tester.scrollUntilVisible(
      find.text('Выйти без сохранения'),
      150,
      scrollable: entryScroll,
    );
    await capture('entry-exit-compact');
    await tester.tap(find.text('Выйти без сохранения'));
    await capture('entry-discard-confirmation-compact');
    await tester.tap(find.text('Остаться'));
    await tester.pumpAndSettle();
    navigator.pop();
    await tester.pumpAndSettle();
    for (final mode in ['receipt', 'issue', 'inventory']) {
      // Предварительно открываем тестовую SQLite вне fake async.
      await tester.runAsync(() => c.store.row(c.scope, 'drafts', mode));
      unawaited(
        navigator.push<void>(
          MaterialPageRoute(builder: (_) => OperationPage(c, mode)),
        ),
      );
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pumpAndSettle();
      await capture('operation-$mode-compact');
      if (mode == 'issue') {
        await tester.tap(find.byKey(const ValueKey('issue-reset')));
        await capture('issue-reset-confirmation-compact');
        await tester.tap(find.text('Отмена'));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('operation-repair-null')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('AG-WORK-R000007 — КамАЗ').last);
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pumpAndSettle();
        await tester.scrollUntilVisible(
          find.text('Запчасти для ремонта'),
          150,
          scrollable: find
              .descendant(
                of: find.byType(OperationPage),
                matching: find.byType(Scrollable),
              )
              .first,
        );
        await capture('issue-repair-summary-compact');
        c.data['repairs']!.single['work_status'] = 'completed';
        c.repaint();
        await tester.scrollUntilVisible(
          find.byKey(const ValueKey('operation-repair-7')),
          -150,
          scrollable: find
              .descendant(
                of: find.byType(OperationPage),
                matching: find.byType(Scrollable),
              )
              .first,
        );
        await capture('issue-completed-repair-draft-compact');
        c.data['repairs']!.single['work_status'] = 'in_progress';
        c.repaint();
      }
      final scroll = find
          .descendant(
            of: find.byType(OperationPage),
            matching: find.byType(Scrollable),
          )
          .first;
      await tester.scrollUntilVisible(
        find.byKey(const ValueKey('operation-position-search')),
        200,
        scrollable: scroll,
      );
      await capture('operation-$mode-search');
      navigator.pop();
      await tester.pumpAndSettle();
    }
    await tester.pumpWidget(const SizedBox());
    c.dispose();
    await c.store.close();
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
}
