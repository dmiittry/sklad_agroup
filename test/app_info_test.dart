import 'package:agroup_storekeeper/data/app_info.dart';
import 'package:agroup_storekeeper/data/controller.dart';
import 'package:agroup_storekeeper/data/store.dart';
import 'package:agroup_storekeeper/main.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('settings show actual installed version and build number', (
    tester,
  ) async {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      AppBuildInfo.channel,
      (call) async => {
        'version': '9.8.7',
        'build': '4321',
        'package': 'ru.agroup.agroup_storekeeper',
      },
    );
    final store = Store(NativeDatabase.memory());
    final c = WarehouseController(store)
      ..session = {
        'expires_at': DateTime.now()
            .add(const Duration(days: 1))
            .toIso8601String(),
        'profile': {'name': 'Кладовщик', 'username': 'keeper'},
      };
    await tester.pumpWidget(WarehouseApp(c));
    await tester.tap(find.text('Настройки'));
    await tester.pumpAndSettle();
    expect(find.text('9.8.7 (сборка 4321)'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    c.dispose();
    await store.close();
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      AppBuildInfo.channel,
      null,
    );
  });
}
