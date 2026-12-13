import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:agroup_storekeeper/data/controller.dart';
import 'package:agroup_storekeeper/data/store.dart';
import 'package:agroup_storekeeper/main.dart';

void main() {
  testWidgets('login explains offline preparation and requires credentials', (
    tester,
  ) async {
    final store = Store(NativeDatabase.memory());
    final controller = WarehouseController(store);
    await tester.pumpWidget(WarehouseApp(controller));
    expect(find.text('Войти'), findsOneWidget);
    expect(find.text('Адрес сайта'), findsNothing);
    expect(find.text('Логин'), findsOneWidget);
    expect(find.textContaining('Первый вход'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    controller.dispose();
    await store.close();
  });
  testWidgets(
    'dashboard remains usable offline and offers all warehouse modes and full sync',
    (tester) async {
      final store = Store(NativeDatabase.memory());
      final c = WarehouseController(store)
        ..scope = 'a'
        ..session = {
          'profile': {'name': 'Иван Кладовщик', 'user_id': 1},
          'expires_at': DateTime.now()
              .add(const Duration(days: 1))
              .toUtc()
              .toIso8601String(),
        };
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1;
      await tester.pumpWidget(WarehouseApp(c));
      expect(find.textContaining('Офлайн'), findsOneWidget);
      expect(find.text('Приёмка'), findsWidgets);
      expect(find.text('Выдача'), findsWidgets);
      expect(find.text('Пересчёт'), findsOneWidget);
      tester.view.physicalSize = const Size(360, 640);
      await tester.pumpAndSettle();
      expect(find.text('Приёмка').hitTestable(), findsOneWidget);
      expect(find.text('Выдача').hitTestable(), findsOneWidget);
      expect(find.text('Пересчёт').hitTestable(), findsOneWidget);
      await tester.tap(find.text('Настройки'));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('Синхронизировать всё'),
        150,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('Синхронизировать всё'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      c.dispose();
      await store.close();
    },
  );
}
