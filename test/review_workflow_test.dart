import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:agroup_storekeeper/data/controller.dart';
import 'package:agroup_storekeeper/data/store.dart';
import 'package:agroup_storekeeper/main.dart';
import 'package:agroup_storekeeper/ui/review.dart';
import 'package:agroup_storekeeper/ui/theme.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

class OfflineReviewController extends WarehouseController {
  OfflineReviewController(super.store);
  @override
  Future<void> sync({required bool full, bool conditional = false}) async {}
}

Future<OfflineReviewController> prepare() async {
  final c = OfflineReviewController(Store(NativeDatabase.memory()))
    ..scope = 'review-test'
    ..session = {
      'expires_at': DateTime.now()
          .add(const Duration(days: 1))
          .toIso8601String(),
      'profile': {'user_id': 7, 'name': 'Иван Кладовщик'},
    };
  await c.store.put(c.scope, 'warehouses', '2', {
    'id': 2,
    'name': 'Основной склад',
  });
  for (final part in [
    {'id': 1, 'name': 'Тормоз', 'unit_id': 1},
    {'id': 2, 'name': 'Фильтр', 'article': 'OF-42', 'unit_id': 1},
  ]) {
    await c.store.put(c.scope, 'parts', '${part['id']}', part);
  }
  await c.store.put(c.scope, 'units', '1', {'id': 1, 'unit': 'шт.'});
  await c.store.put(c.scope, 'operations', '582', {
    'id': 582,
    'version': 3,
    'created_by': 7,
    'status': 'posted',
    'kind': 'balance',
    'warehouse_id': 2,
    'comment': 'Со сканера',
    'review': {'status': 'correction', 'reason': 'Проверить запчасть и место'},
    'lines': [
      {
        'id': 71,
        'part_id': 1,
        'container': '',
        'storage_location': '',
        'quality': 'new',
        'quantity': '3',
        'comment': '',
      },
    ],
  });
  await c.reload();
  return c;
}

Future<void> database(WidgetTester tester) async {
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 30)),
  );
  await tester.pumpAndSettle();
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
    'offline draft preserves every row field; resend queues one proposal without changing accounted lines',
    (tester) async {
      final c = (await tester.runAsync(prepare))!;
      addTearDown(() async {
        c.dispose();
        await c.store.close();
      });
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      Future<void> open() async {
        await tester.pumpWidget(
          RepaintBoundary(
            key: const ValueKey('capture'),
            child: MaterialApp(
              theme: warehouseTheme(),
              home: ReviewEditor(c, c.rows('operations').single),
            ),
          ),
        );
        await database(tester);
      }

      await open();
      await capture(tester, 'review-editor-360');
      await tester.tap(find.text('Выбрать другую запчасть'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField).last, 'OF-42');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Фильтр'));
      await tester.pumpAndSettle();
      for (final entry in {
        'container': 'К2',
        'storage_location': 'Полка 5',
        'quantity': '6',
        'comment': 'Проверено по фото',
      }.entries) {
        final field = find.byKey(ValueKey('71-${entry.key}'));
        await tester.ensureVisible(field);
        await tester.enterText(field, entry.value);
      }
      final quality = find.byKey(const ValueKey('71-quality'));
      await tester.ensureVisible(quality);
      await tester.tap(quality);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Восстановленное').last);
      await tester.pumpAndSettle();
      final save = find.text('Сохранить черновик и выйти');
      await tester.ensureVisible(save);
      await tester.tap(save);
      await database(tester);
      final draft = await tester.runAsync(
        () => c.store.row(c.scope, 'review_drafts', '582:3'),
      );
      expect(draft!['lines'][0], containsPair('part_id', 2));
      expect(draft['lines'][0], containsPair('quality', 'restored'));
      expect(c.outbox, isEmpty);
      await tester.runAsync(
        () => c.store.replaceSnapshot(c.scope, {
          'operations': c.rows('operations'),
        }, 'now'),
      );
      await tester.pumpWidget(const SizedBox());
      await open();
      expect(find.text('Фильтр'), findsWidgets);
      await tester.ensureVisible(find.byKey(const ValueKey('71-quantity')));
      expect(
        tester
            .widget<TextFormField>(find.byKey(const ValueKey('71-quantity')))
            .initialValue,
        '6',
      );
      final send = find.text('Отправить на подтверждение');
      await tester.scrollUntilVisible(
        send,
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.ensureVisible(send);
      await tester.tap(send);
      await database(tester);
      expect(c.outbox.single.action, 'balance_review');
      final payload = jsonDecode(c.outbox.single.payload) as Map;
      expect(payload['version'], 3);
      expect(payload['lines'][0], containsPair('storage_location', 'Полка 5'));
      expect(payload['lines'][0], containsPair('comment', 'Проверено по фото'));
      expect(c.rows('operations').single['lines'][0]['quantity'], '3');
      expect(
        await tester.runAsync(
          () => c.store.row(c.scope, 'review_drafts', '582:3'),
        ),
        isNull,
      );
      await tester.runAsync(
        () => expectLater(
          c.saveReview(Map<String, dynamic>.from(payload)),
          throwsA(isA<Exception>()),
        ),
      );
    },
  );

  testWidgets(
    'journal filters returned documents and searches their rows on compact screen',
    (tester) async {
      final c = (await tester.runAsync(prepare))!;
      addTearDown(() async {
        c.dispose();
        await c.store.close();
      });
      tester.view.physicalSize = const Size(412, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        RepaintBoundary(key: const ValueKey('capture'), child: WarehouseApp(c)),
      );
      await tester.tap(find.text('Журнал'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Корректировка'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('journal-search')),
        '582 тормоз',
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('№582'), findsWidgets);
      await capture(tester, 'review-journal-412');
      await tester.enterText(
        find.byKey(const ValueKey('journal-search')),
        'нет такого',
      );
      await tester.pumpAndSettle();
      expect(find.text('Ввод и корректировка №582'), findsNothing);
    },
  );

  test('delivery receipt updates journal immediately and preserves newer server versions', () async {
    final c = await prepare();
    final original = c.rows('operations').single;
    final accepted = {
      ...original,
      'version': 4,
      'review': {'status': 'submitted'},
    };
    await c.acceptReviewResult(accepted);
    await c.reload();
    expect(c.rows('operations').single['review']['status'], 'submitted');
    final confirmed = {...original, 'version': 5, 'review': null};
    await c.store.put(c.scope, 'operations', '582', confirmed);
    await c.acceptReviewResult(accepted);
    await c.reload();
    expect(c.rows('operations').single['version'], 5);
    expect(c.rows('operations').single['review'], isNull);
    c.dispose();
    await c.store.close();
  });

  test('notification delivery waits for Android permission, retries and does not resend delivered events', () async {
    final c = await prepare();
    await c.store.put(c.scope, 'notifications', 'a', {
      'id': 'a',
      'operation_id': 582,
      'read': true,
      'delivered': false,
    });
    c.notificationSink = (_) async => false;
    await c.deliverNotifications();
    expect(
      (await c.store.row(c.scope, 'notifications', 'a'))!['delivered'],
      isFalse,
    );
    var delivered = 0;
    c.notificationSink = (_) async {
      delivered++;
      return true;
    };
    await c.deliverNotifications();
    await c.deliverNotifications();
    expect(delivered, 1);
    expect((await c.store.row(c.scope, 'notifications', 'a'))!['read'], isTrue);
    c.dispose();
    await c.store.close();
  });
}
