import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:agroup_storekeeper/data/store.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'offline_test.dart' show FakeApi, controller;

class OperationApi extends FakeApi {
  final requests = <String>[];
  bool oldServer = false;
  bool wrongWarehouse = false;
  bool truncated = false;
  String? failDataset;
  Map<String, List<Map<String, dynamic>>> datasets = {};

  @override
  Future<Map<String, dynamic>> json(
    String path, {
    Map<String, dynamic>? body,
  }) async {
    requests.add(path);
    if (offline) throw const SocketException('offline');
    if (path == 'profile/') return {};
    if (path == 'snapshot/' && !oldServer) {
      final mode = body!['mode'] as String;
      final warehouse = body['warehouse_id'] as int;
      datasets = {
        'parts': [
          {
            'id': 1,
            'name': 'Новое имя',
            'barcodes': ['001'],
          },
        ],
        'units': [],
        'warehouses': [
          {'id': warehouse, 'name': 'Обновлённый склад'},
        ],
        'operations': [
          {'id': 77, 'warehouse_id': warehouse, 'client_id': 'issued'},
        ],
        if (mode == 'receipt')
          'purchases': [
            {
              'id': 10,
              'warehouse_id': warehouse,
              'part_id': 1,
              'remaining': '7',
            },
          ],
        if (mode == 'receipt') 'locations': [],
        if (mode != 'receipt')
          'stock': [
            {
              'id': 10,
              'warehouse_id': wrongWarehouse ? 2 : warehouse,
              'part_id': 1,
              'available': '7',
              'quantity': '10',
              'physical': '7',
              'container': 'А',
              'storage_location': '1',
              'quality': 'new',
              'stock_fingerprint': 'new-fingerprint',
            },
          ],
        if (mode == 'issue') 'repairs': [],
      };
      return {
        'id': 'mode-test',
        'created_at': '2026-10-06T00:00:00Z',
        'mode': mode,
        'warehouse_id': warehouse,
        'datasets': datasets.map((key, rows) => MapEntry(key, rows.length)),
      };
    }
    if (path.startsWith('snapshot/mode-test/')) {
      final dataset = path.split('/')[2];
      if (dataset == failDataset) {
        throw const SocketException('page interrupted');
      }
      return {
        'results': truncated && dataset == 'parts' ? [] : datasets[dataset],
        'next_offset': null,
      };
    }
    return super.json(path, body: body);
  }

  @override
  Future<Uint8List> photo(String path) =>
      throw StateError('Partial refresh must not load photos');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  Future<Store> initialStore() async {
    final store = Store(NativeDatabase.memory());
    await store.replaceSnapshot('test-user-a', {
      'parts': [
        {
          'id': 1,
          'name': 'Старое имя',
          'photo': {'hash': 'cached-hash'},
        },
      ],
      'stock': [
        {
          'id': 10,
          'warehouse_id': 1,
          'part_id': 1,
          'available': '10',
          'container': 'А',
          'storage_location': '1',
          'quality': 'new',
        },
        {'id': 20, 'warehouse_id': 2, 'part_id': 1, 'available': '30'},
      ],
      'purchases': [
        {'id': 10, 'warehouse_id': 1, 'part_id': 1, 'remaining': '10'},
        {'id': 20, 'warehouse_id': 2, 'part_id': 1, 'remaining': '30'},
      ],
      'warehouses': [
        {'id': 1, 'name': 'Первый'},
        {'id': 2, 'name': 'Второй'},
      ],
      'locations': [
        {'id': 1, 'warehouse_id': 1},
        {'id': 2, 'warehouse_id': 2},
      ],
      'operations': [],
    }, '2026-10-01T00:00:00Z');
    await store.put('test-user-a', 'drafts', 'inventory', {
      'lines': [
        {'part_id': 1, 'quantity': '5', 'stock_fingerprint': 'old-fingerprint'},
      ],
    });
    await store.enqueue('test-user-a', 'issued', 'operation', {
      'kind': 'issue',
      'warehouse_id': 1,
      'lines': [
        {
          'part_id': 1,
          'quantity': '3',
          'container': 'А',
          'storage_location': '1',
          'quality': 'new',
        },
      ],
    });
    await store.enqueue('test-user-a', 'unrelated-card', 'part', {
      'barcode': '002',
    });
    return store;
  }

  for (final mode in ['receipt', 'issue', 'inventory']) {
    test(
      '$mode refresh preserves other warehouses, photos, drafts and queue',
      () async {
        final store = await initialStore();
        final api = OperationApi();
        final c = await controller(store, api, Directory('.dart_tool'));
        final draft = await store.row(c.scope, 'drafts', 'inventory');
        final queue = c.outbox.map((command) => command.toJson()).toList();
        expect(await c.refreshOperation(mode, 1), isTrue);
        expect(api.committed, isEmpty);
        expect(api.uploads, 0);
        expect(c.outbox.map((command) => command.toJson()).toList(), queue);
        expect(await store.row(c.scope, 'drafts', 'inventory'), draft);
        expect(c.lastSync, '2026-10-01T00:00:00Z');
        expect(c.rows('parts').single['photo'], {'hash': 'cached-hash'});
        expect(c.rows('parts').single['name'], 'Новое имя');
        expect(c.rows('warehouses').map((row) => row['id']).toSet(), {1, 2});
        final name = mode == 'receipt' ? 'purchases' : 'stock';
        expect(
          c.rows(name).firstWhere((row) => row['warehouse_id'] == 2)['id'],
          20,
        );
        if (mode == 'receipt') {
          expect(c.rows('stock').first['available'], '10');
          expect(c.rows('locations').single['warehouse_id'], 2);
        } else {
          final stock = c
              .rows('stock')
              .firstWhere((row) => row['warehouse_id'] == 1);
          expect(
            c.localRemaining(stock, 'issue', 1),
            7,
          ); // Не вычитаем принятую выдачу дважды.
          expect(c.rows('purchases').first['remaining'], '10');
        }
        c.dispose();
        await store.close();
      },
    );
  }

  for (final failure in [
    'offline',
    'page',
    'warehouse',
    'truncated',
    'old-server',
  ]) {
    test('partial refresh $failure keeps the previous complete data', () async {
      final store = await initialStore();
      final api = OperationApi()
        ..offline = failure == 'offline'
        ..failDataset = failure == 'page' ? 'operations' : null
        ..wrongWarehouse = failure == 'warehouse'
        ..truncated = failure == 'truncated'
        ..oldServer = failure == 'old-server';
      final c = await controller(store, api, Directory('.dart_tool'));
      final before = jsonEncode(c.data);
      expect(await c.refreshOperation('issue', 1), isFalse);
      expect(jsonEncode(c.data), before);
      expect(c.outbox.length, 2);
      expect(c.syncing, isFalse);
      if (failure == 'old-server') {
        expect(api.requests, ['profile/', 'snapshot/']);
        expect(c.notice, contains('обновление сайта'));
      }
      c.dispose();
      await store.close();
    });
  }
}
