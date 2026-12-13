import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/material.dart';
import 'package:integration_test/integration_test.dart';
import 'package:agroup_storekeeper/data/controller.dart';
import 'package:agroup_storekeeper/data/store.dart';
import 'package:agroup_storekeeper/data/api.dart';

import 'dart:typed_data';

import 'package:agroup_storekeeper/main.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
    'local pilot downloads full data and photos then sends warehouse documents',
    (tester) async {
      final c = WarehouseController(Store());
      await c.initialize();
      await c.login(
        'http://10.0.2.2:8014',
        'warehouse-pilot',
        'local-warehouse-pilot-only',
      );
      while (c.syncing) {
        await Future<void>.delayed(const Duration(milliseconds: 200));
      }
      expect(c.rows('parts'), isNotEmpty, reason: c.notice);
      expect(c.rows('warehouses'), isNotEmpty);
      for (final part in c.rows('parts').where((p) => p['photo'] != null)) {
        expect(await File(c.photoPath(part)).exists(), isTrue);
      }
      final warehouse = c.rows('warehouses').first['id'];
      final purchase = c.rows('purchases').first;
      await c.saveOperation({
        'kind': 'receipt',
        'warehouse_id': warehouse,
        'occurred_at': DateTime.now().toUtc().toIso8601String(),
        'lines': [
          {
            'part_id': purchase['part_id'],
            'purchase_line_id': purchase['id'],
            'quantity': '1',
            'container': 'К-1',
            'storage_location': 'Стеллаж А / полка 2',
            'quality': 'new',
          },
        ],
      });
      while (c.syncing) {
        await Future<void>.delayed(const Duration(milliseconds: 200));
      }
      expect(c.outbox.last.status, 'done');
      await c.sync(full: true);
      expect(c.rows('operations').any((r) => r['kind'] == 'receipt'), isTrue);
      await tester.pumpWidget(WarehouseApp(c));
      await tester.pumpAndSettle();
      expect(find.text('Рабочий день'), findsOneWidget);
      expect(find.textContaining('Связь с сайтом'), findsOneWidget);
      final onlineApi = c.api!;
      c.api = OfflineApi();
      await c.sync(full: false);
      final firstPart = c.rows('parts').firstWhere((p) => p['photo'] != null);
      await c.savePart({
        'name': 'Офлайн · учебная карточка',
        'barcode': 'PILOT-${DateTime.now().microsecondsSinceEpoch}',
        'manufacturer': '',
        'comment': 'Проверка автономной очереди',
        'unit_id': c.rows('units').first['id'],
      }, photo: c.photoPath(firstPart));
      while (c.syncing) {
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
      expect(c.outbox.last.status, 'queued');
      expect(await File(c.outbox.last.photoPath!).exists(), isTrue);
      await tester.pumpAndSettle();
      expect(find.textContaining('Офлайн'), findsOneWidget);
      await tester.tap(find.text('Каталог'));
      await tester.pumpAndSettle();
      c.api = onlineApi;
      await c.sync(full: true);
      expect(c.outbox.last.status, 'done');
      await tester.tap(find.text('Настройки'));
      await tester.pumpAndSettle();
      expect(find.text('Синхронизировать всё'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      c.dispose();
      await c.store.close();
    },
  );
}

class OfflineApi implements WarehouseApi {
  @override
  Future<Map<String, dynamic>> json(
    String path, {
    Map<String, dynamic>? body,
  }) async => throw const SocketException('Учебный обрыв связи');
  @override
  Future<Uint8List> photo(String path) async =>
      throw const SocketException('Учебный обрыв связи');
  @override
  Future<Map<String, dynamic>> upload(
    int partId,
    String version,
    String path,
  ) async => throw const SocketException('Учебный обрыв связи');
  @override
  void close() {}
}
