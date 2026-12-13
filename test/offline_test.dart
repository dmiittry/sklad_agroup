import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:uuid/uuid.dart';
import 'package:agroup_storekeeper/data/api.dart';
import 'package:agroup_storekeeper/data/controller.dart';
import 'package:agroup_storekeeper/data/store.dart';

class FakeApi implements WarehouseApi {
  bool offline = false;
  bool loseCommandResponse = false;
  bool breakPhotos = false;
  final committed = <String, Map<String, dynamic>>{};
  int uploads = 0;
  final photoBytes = Uint8List.fromList([1, 2, 3, 4, 5]);
  late final hash = sha256.convert(photoBytes).toString();
  @override
  Future<Map<String, dynamic>> json(
    String path, {
    Map<String, dynamic>? body,
  }) async {
    if (offline) throw const SocketException('test offline');
    if (path == 'profile/') return {};
    if (path == 'commands/') {
      final id = body!['client_id'] as String;
      committed.putIfAbsent(
        id,
        () => {'id': committed.length + 1, 'version': '2026-10-05T00:00:00Z'},
      );
      if (loseCommandResponse) {
        loseCommandResponse = false;
        throw const SocketException('lost reply');
      }
      return {'result': committed[id]};
    }
    if (path == 'snapshot/') {
      return {
        'id': 'snapshot-test',
        'created_at': '2026-10-05T00:00:00Z',
        'datasets': {'parts': 1, 'units': 0},
      };
    }
    if (path.contains('/parts/')) {
      return {
        'results': [
          {
            'id': 1,
            'name': 'С сайта',
            'barcodes': ['00123'],
            'version': '2026-10-05T00:00:00Z',
            'photo': {'hash': hash, 'path': 'parts/1/photo/'},
          },
        ],
        'next_offset': null,
      };
    }
    return {'results': [], 'next_offset': null};
  }

  @override
  Future<Uint8List> photo(String path) async {
    if (breakPhotos) throw const SocketException('photo disconnected');
    return photoBytes;
  }

  @override
  Future<Map<String, dynamic>> upload(
    int partId,
    String version,
    String path,
  ) async {
    if (breakPhotos) throw const SocketException('upload disconnected');
    uploads++;
    return {'id': partId, 'version': '2026-10-05T00:00:01Z'};
  }

  @override
  void close() {}
}

Future<WarehouseController> controller(
  Store store,
  FakeApi api,
  Directory files,
) async {
  final c = WarehouseController(store);
  c.scope = 'test-user-a';
  c.files = files;
  c.api = api;
  c.session = {
    'server': 'https://example.test',
    'expires_at': DateTime.now()
        .add(const Duration(days: 1))
        .toUtc()
        .toIso8601String(),
    'profile': {'user_id': 1},
  };
  await c.reload();
  return c;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory files;
  setUp(() async {
    files = await Directory('.dart_tool/offline-tests/${const Uuid().v4()}')
        .create(recursive: true);
  });

  test(
    'queue and drafts survive restart and are separated between users',
    () async {
      final path = File('${files.path}/database.sqlite3');
      var store = Store(NativeDatabase(path));
      await store.enqueue('a', 'command-a', 'part', {
        'barcode': '0000123',
      }, photoPath: '${files.path}/photo');
      await store.put('a', 'drafts', 'receipt', {'quantity': '3'});
      await store.close();
      store = Store(NativeDatabase(path));
      expect((await store.queue('a')).single.photoPath, '${files.path}/photo');
      expect((await store.row('a', 'drafts', 'receipt'))!['quantity'], '3');
      expect(await store.queue('b'), isEmpty);
      expect(await store.rows('b', 'drafts'), isEmpty);
      await store.close();
    },
  );

  test(
    'lost server acknowledgement retries the same UUID exactly once',
    () async {
      final store = Store(NativeDatabase.memory());
      final api = FakeApi()..loseCommandResponse = true;
      final c = await controller(store, api, files);
      await store.enqueue(c.scope, 'stable-id', 'part', {
        'barcode': '000123',
        'name': 'Фильтр',
      });
      await c.sync(full: false);
      expect(api.committed.length, 1);
      expect((await store.queue(c.scope)).single.status, 'queued');
      expect(c.online, isFalse);
      await c.sync(full: false);
      expect(api.committed.length, 1);
      expect((await store.queue(c.scope)).single.status, 'done');
      c.dispose();
      await store.close();
    },
  );

  test('card tick waits for photo and photo stage survives restart', () async {
    final database = File('${files.path}/photo.sqlite3');
    final photo = await File('${files.path}/captured').writeAsBytes([9, 8, 7]);
    var store = Store(NativeDatabase(database));
    final api = FakeApi()..breakPhotos = true;
    var c = await controller(store, api, files);
    await store.enqueue(c.scope, 'photo-command', 'part', {
      'barcode': '000123',
      'name': 'Фильтр',
    }, photoPath: photo.path);
    await c.sync(full: false);
    expect((await store.queue(c.scope)).single.status, 'photo');
    expect(c.catalog.single['_synced'], isFalse);
    c.dispose();
    await store.close();
    store = Store(NativeDatabase(database));
    api.breakPhotos = false;
    c = await controller(store, api, files);
    await c.sync(full: false);
    expect(api.committed.length, 1);
    expect(api.uploads, 1);
    expect(c.catalog.single['_synced'], isTrue);
    expect(await photo.exists(), isTrue);
    c.dispose();
    await store.close();
  });

  test('interrupted full sync preserves previous complete database and then caches photos', () async {
    final store = Store(NativeDatabase.memory());
    final api = FakeApi()..breakPhotos = true;
    final c = await controller(store, api, files);
    await store.replaceSnapshot(c.scope, {
      'parts': [
        {'id': 10, 'name': 'Старая полная база'},
      ],
    }, '2026-10-01T00:00:00Z');
    await c.sync(full: true);
    expect(c.rows('parts').single['id'], 10);
    expect(c.lastSync, '2026-10-01T00:00:00Z');
    api.breakPhotos = false;
    await c.sync(full: true);
    expect(c.rows('parts').single['id'], 1);
    expect(
      await File(c.photoPath(c.rows('parts').single)).readAsBytes(),
      api.photoBytes,
    );
    c.dispose();
    await store.close();
  });

  test('offline issue reduces local availability including sent commands until snapshot catches up', () async {
    final store = Store(NativeDatabase.memory());
    final c = await controller(store, FakeApi(), files);
    final position = {
      'id': 1,
      'part_id': 9,
      'warehouse_id': 2,
      'container': 'А',
      'storage_location': '1',
      'quality': 'new',
      'available': '10',
    };
    await store.enqueue(c.scope, 'issued', 'operation', {
      'kind': 'issue',
      'warehouse_id': 2,
      'lines': [
        {...position, 'quantity': '3'},
      ],
    });
    await store.mark(
      (await store.queue(c.scope)).single.sequence,
      'done',
      result: {'id': 55},
    );
    await c.reload();
    expect(c.localRemaining(position, 'issue', 2), 7);
    c.data['operations'] = [
      {'client_id': 'issued'},
    ];
    expect(c.localRemaining({...position, 'available': '7'}, 'issue', 2), 7);
    c.dispose();
    await store.close();
  });

  test(
    'later website edits supersede acknowledged local card values',
    () async {
      final store = Store(NativeDatabase.memory());
      final c = await controller(store, FakeApi(), files);
      await store.enqueue(c.scope, 'old-edit', 'part', {
        'id': 1,
        'barcode': '00123',
        'name': 'Старое имя',
      });
      await store.mark(
        (await store.queue(c.scope)).single.sequence,
        'done',
        result: {'id': 1, 'version': '2026-10-01T00:00:00Z'},
      );
      await store.put(c.scope, 'parts', '1', {
        'id': 1,
        'name': 'Правка механика',
        'barcodes': ['00123'],
        'version': '2026-10-05T00:00:00Z',
      });
      await c.reload();
      expect(c.catalog.single['name'], 'Правка механика');
      c.dispose();
      await store.close();
    },
  );

  test(
    'new local identifiers resolve dependencies after an explicit correction',
    () async {
      final store = Store(NativeDatabase.memory());
      final c = await controller(store, FakeApi(), files);
      await store.enqueue(c.scope, 'new-id', 'part', {'barcode': '00123'});
      await store.mark(
        (await store.queue(c.scope)).single.sequence,
        'done',
        result: {'id': 99},
      );
      await store.put(c.scope, 'aliases', 'old-id', {'id': 'new-id'});
      await c.reload();
      expect(
        await c.resolvePayload({
          'lines': [
            {'part_id': 'local:old-id'},
          ],
        }),
        {
          'lines': [
            {'part_id': 99},
          ],
        },
      );
      c.dispose();
      await store.close();
    },
  );

  test(
    'catalog uses creation date even when an older part was just edited',
    () async {
      final store = Store(NativeDatabase.memory());
      final c = await controller(store, FakeApi(), files);
      c.data['parts'] = [
        {
          'id': 99,
          'name': 'А — старый',
          'created_at': '2000-01-01T00:00:00Z',
          'version': '2026-10-06T00:00:00Z',
        },
        {
          'id': 5,
          'name': 'Я — новый',
          'created_at': '2001-01-01T00:00:00Z',
          'version': '2001-01-01T00:00:00Z',
        },
      ];
      await store.enqueue(c.scope, 'edit-old', 'part', {
        'id': 99,
        'barcode': '99',
        'name': 'Правка старого',
      });
      await store.enqueue(c.scope, 'new-offline', 'part', {
        'barcode': '001',
        'name': 'Офлайн',
      });
      c.outbox = await store.queue(c.scope);
      expect(c.catalog.map((part) => part['id']), ['local:new-offline', 5, 99]);
      expect(c.catalog.last['created_at'], '2000-01-01T00:00:00Z');
      c.dispose();
      await store.close();
    },
  );

  test('offline creation date survives correction, restart and an older API snapshot', () async {
    final path = File('${files.path}/catalog.sqlite3');
    var store = Store(NativeDatabase(path));
    var c = await controller(store, FakeApi(), files);
    await store.enqueue(c.scope, 'first-save', 'part', {
      'barcode': '001',
      'name': 'Карточка',
    });
    await c.reload();
    final firstCreated = c.catalog.single['created_at'];
    final sequence = c.outbox.single.sequence;
    await store.amend(sequence, {
      'barcode': '001',
      'name': 'Исправленная',
    }, 'corrected');
    c.dispose();
    await store.close();
    store = Store(NativeDatabase(path));
    c = await controller(store, FakeApi(), files);
    expect(c.catalog.single['created_at'], firstCreated);
    await store.mark(
      sequence,
      'done',
      result: {'id': 8, 'version': '2026-10-05T00:00:00Z'},
    );
    await store.put(c.scope, 'parts', '8', {
      'id': 8,
      'name': 'С сайта',
      'version': '2026-10-06T00:00:00Z',
    });
    await c.reload();
    expect(c.catalog.single['name'], 'С сайта');
    expect(c.catalog.single['created_at'], firstCreated);
    c.dispose();
    await store.close();
  });

  test(
    'old snapshots without creation dates stay deterministic after edits',
    () async {
      final store = Store(NativeDatabase.memory());
      final c = await controller(store, FakeApi(), files);
      c.data['parts'] = [
        {'id': 1, 'name': 'Я', 'version': '2026-10-06T00:00:00Z'},
        {'id': 10, 'name': 'А'},
        {'id': 2, 'name': 'Б'},
      ];
      await store.enqueue(c.scope, 'edit-old', 'part', {
        'id': 1,
        'barcode': '001',
      });
      c.outbox = await store.queue(c.scope);
      expect(c.catalog.map((part) => part['id']), [10, 2, 1]);
      c.dispose();
      await store.close();
    },
  );

  test('server address validation prevents sending credentials to arbitrary paths or plain internet HTTP', () {
    expect(() => serverUri('http://example.com'), throwsFormatException);
    expect(
      () => serverUri('https://user:password@example.com'),
      throwsFormatException,
    );
    expect(() => serverUri('https://example.com/path'), throwsFormatException);
    expect(serverUri('https://example.com').host, 'example.com');
  });
}
