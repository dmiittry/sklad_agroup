import 'dart:convert';

import 'package:agroup_storekeeper/data/background_sync.dart';
import 'package:agroup_storekeeper/data/controller.dart';
import 'package:agroup_storekeeper/data/store.dart';
import 'package:agroup_storekeeper/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:workmanager/workmanager.dart';
import 'package:uuid/uuid.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
    'native Android worker downloads new data and photos into the shared database',
    (tester) async {
      final c = WarehouseController(Store());
      await c.initialize(
        background: true,
      ); // Не обращаться к сохранённому адресу автоматически.
      c.configureBackground = (enabled, minutes) =>
          BackgroundSync.configure(enabled, minutes, c.scope);
      await c.login(
        'http://10.0.2.2:8014',
        'warehouse-pilot',
        'local-warehouse-pilot-only',
      );
      while (c.syncing) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      expect(c.rows('parts'), isNotEmpty, reason: c.notice);
      final snapshot = c.snapshotRevision;
      expect(snapshot, isNotNull);
      await c.setAutoRefresh(true, 60);
      final photoPart = c.rows('parts').firstWhere((p) => p['photo'] != null);
      final name = 'Фоновая карточка ${DateTime.now().microsecondsSinceEpoch}';
      await c.store.remove(c.scope, 'settings', 'background_sync');
      c.foregroundActive = false;
      await c.store.enqueue(c.scope, const Uuid().v4(), 'part', {
        'barcode': 'BG-${DateTime.now().microsecondsSinceEpoch}',
        'name': name,
        'unit_id': c.rows('units').first['id'],
      }, photoPath: c.photoPath(photoPart));
      await Workmanager().registerOneOffTask(
        'test-${DateTime.now().microsecondsSinceEpoch}',
        backgroundSyncName,
        inputData: {'scope': c.scope},
      );
      final deadline = DateTime.now().add(const Duration(seconds: 90));
      Map<String, dynamic>? result;
      while (DateTime.now().isBefore(deadline)) {
        result = await c.store.row(c.scope, 'settings', 'background_sync');
        if (result != null) break;
        await Future<void>.delayed(const Duration(milliseconds: 250));
      }
      expect(result, isNotNull, reason: 'WorkManager не записал результат');
      expect(result!['ok'], isTrue, reason: '${result['message']}');
      await c.reload();
      expect(
        c.rows('parts').any((p) => p['name'] == name),
        isTrue,
        reason: c.outbox.last.error,
      );
      expect(c.snapshotRevision, isNot(snapshot));
      expect(c.outbox.last.status, 'done');
      expect(jsonDecode(c.outbox.last.result!)['id'], isNotNull);
      await tester.pumpWidget(WarehouseApp(c));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Настройки'));
      await tester.pumpAndSettle();
      expect(find.text('Каждые 60 минут'), findsOneWidget);
      expect(find.textContaining('каждую минуту'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      await c.setAutoRefresh(false, 60);
      c.dispose();
      await c.store.close();
    },
  );
}
