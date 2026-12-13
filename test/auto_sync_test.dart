import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:agroup_storekeeper/data/api.dart';
import 'package:agroup_storekeeper/data/store.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:uuid/uuid.dart';

import 'offline_test.dart' as fixtures;

class RevisionApi extends fixtures.FakeApi {
  String revision = 'a' * 64;
  bool oldServer = false;
  int pages = 0;
  int photos = 0;
  final bodies = <Map<String, dynamic>>[];
  Completer<void>? gate;
  final entered = Completer<void>();
  @override
  Future<Map<String, dynamic>> json(
    String path, {
    Map<String, dynamic>? body,
  }) async {
    if (path == 'profile/' && gate != null) {
      if (!entered.isCompleted) entered.complete();
      await gate!.future;
    }
    if (path == 'snapshot/') {
      bodies.add({...?body});
      if (!oldServer && body?['known_revision'] == revision) {
        return {'unchanged': true, 'revision': revision};
      }
      return {
        ...await super.json(path, body: body),
        if (!oldServer) 'revision': revision,
      };
    }
    if (path.startsWith('snapshot/')) pages++;
    return super.json(path, body: body);
  }

  @override
  Future<Uint8List> photo(String path) async {
    photos++;
    return super.photo(path);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory files;
  setUp(() async {
    files = await Directory('.dart_tool/auto-sync-tests/${const Uuid().v4()}')
        .create(recursive: true);
  });

  test('unchanged revision avoids pages and photos, preserves drafts and full-sync date', () async {
    final store = Store(NativeDatabase.memory());
    final api = RevisionApi();
    final c = await fixtures.controller(store, api, files);
    addTearDown(() async {
      c.dispose();
      await store.close();
    });
    await c.sync(full: true, conditional: true);
    expect(api.pages, 1);
    expect(api.photos, 1);
    expect(c.snapshotRevision, api.revision);
    final fullDate = c.lastSync;
    await store.put(c.scope, 'drafts', 'issue', {'quantity': '5'});
    await store.enqueue(c.scope, 'send-before-check', 'part', {
      'barcode': '123',
    });
    await c.sync(full: true, conditional: true);
    expect(api.bodies.last['known_revision'], api.revision);
    expect(api.pages, 1);
    expect(api.photos, 1);
    expect(c.lastSync, fullDate);
    expect(c.lastCheck, isNotNull);
    expect((await store.row(c.scope, 'drafts', 'issue'))!['quantity'], '5');
    expect((await store.queue(c.scope)).single.status, 'done');
    api.revision = 'b' * 64;
    await c.sync(full: true, conditional: true);
    expect(c.snapshotRevision, api.revision);
    expect(api.pages, 2);
    expect(api.photos, 1); // Полный снимок использует уже проверенное фото.
    await c.sync(full: true); // Ручное обновление не использует условие.
    expect(api.bodies.last, isEmpty);
    expect(api.pages, 3);
  });

  test('new client falls back to a full download on the old server', () async {
    final store = Store(NativeDatabase.memory());
    final api = RevisionApi()..oldServer = true;
    final c = await fixtures.controller(store, api, files);
    addTearDown(() async {
      c.dispose();
      await store.close();
    });
    await store.replaceSnapshot(
      c.scope,
      {'parts': []},
      'old',
      revision: 'c' * 64,
    );
    await c.reload();
    await c.sync(full: true, conditional: true);
    expect(api.bodies.single['known_revision'], 'c' * 64);
    expect(c.rows('parts').single['name'], 'С сайта');
    expect(c.snapshotRevision, isNull);
    expect(c.online, isTrue);
  });

  test('partial refresh invalidates the full revision even if the server later reverts a change', () async {
    final store = Store(NativeDatabase.memory());
    final api = RevisionApi();
    final c = await fixtures.controller(store, api, files);
    addTearDown(() async {
      c.dispose();
      await store.close();
    });
    await c.sync(full: true);
    final fullDate = c.lastSync;
    await store.replaceOperationSnapshot(
      c.scope,
      {
        'parts': [
          {'id': 1, 'name': 'Временная правка'},
        ],
      },
      'receipt',
      1,
      '2026-10-06T00:00:00Z',
    );
    await c.reload();
    expect(c.snapshotRevision, isNull);
    expect(c.lastSync, fullDate);
    await c.sync(full: true, conditional: true);
    expect(api.bodies.last, isEmpty);
    expect(c.rows('parts').single['name'], 'С сайта');
  });

  test(
    'lease excludes another engine, blocks editing and sends each command once',
    () async {
      final file = File('${files.path}/shared.sqlite');
      final firstStore = Store(NativeDatabase(file));
      final secondStore = Store(NativeDatabase(file));
      final api = RevisionApi()..gate = Completer<void>();
      final otherApi = RevisionApi();
      final first = await fixtures.controller(firstStore, api, files);
      final second = await fixtures.controller(secondStore, otherApi, files);
      addTearDown(() async {
        first.dispose();
        second.dispose();
        await firstStore.close();
        await secondStore.close();
      });
      await firstStore.enqueue(first.scope, 'stable-command', 'part', {
        'barcode': '777',
      });
      await second.reload();
      final syncing = first.sync(full: false);
      await api.entered.future;
      await second.sync(full: true);
      expect(otherApi.bodies, isEmpty);
      await expectLater(
        second.amendQueued(second.outbox.single, {'barcode': '888'}),
        throwsA(isA<ApiError>()),
      );
      api.gate!.complete();
      await syncing;
      expect(api.committed.keys, ['stable-command']);
      await second.reload();
      expect(second.outbox.single.status, 'done');
      await expectLater(
        second.retry(second.outbox.single),
        throwsA(isA<ApiError>()),
      );
      expect((await secondStore.queue(second.scope)).single.status, 'done');
      expect(await secondStore.row(second.scope, 'locks', 'sync'), isNull);
    },
  );

  test('expired lease can recover after a stopped engine; former owner cannot release it', () async {
    final file = File('${files.path}/expired.sqlite');
    final a = Store(NativeDatabase(file));
    final b = Store(NativeDatabase(file));
    addTearDown(() async {
      await a.close();
      await b.close();
    });
    final now = DateTime.now();
    expect(await a.acquireSyncLease('scope', 'engine-a', now), isTrue);
    expect(await b.acquireSyncLease('scope', 'engine-b', now), isFalse);
    expect(
      await b.acquireSyncLease(
        'scope',
        'engine-b',
        now.add(const Duration(minutes: 3)),
      ),
      isTrue,
    );
    expect(await a.renewSyncLease('scope', 'engine-a', now), isFalse);
    await a.releaseSyncLease('scope', 'engine-a');
    expect((await b.row('scope', 'locks', 'sync'))!['owner'], 'engine-b');
    expect(await a.acquireSyncLease('another-user', 'engine-a', now), isTrue);
  });

  test('legacy dependency errors resume automatically after the linked card is sent', () async {
    final store = Store(NativeDatabase.memory());
    final api = RevisionApi();
    final c = await fixtures.controller(store, api, files);
    addTearDown(() async {
      c.dispose();
      await store.close();
    });
    await store.enqueue(c.scope, 'parent', 'part', {
      'barcode': '777',
      'name': 'Тормоз',
    });
    await store.enqueue(c.scope, 'operation', 'operation', {
      'kind': 'balance',
      'warehouse_id': 2,
      'lines': [
        {'part_id': 'local:parent', 'quantity': '5'},
      ],
    });
    final rows = await store.queue(c.scope);
    await store.mark(rows.first.sequence, 'error', error: 'Исправьте штрихкод');
    await store.mark(
      rows.last.sequence,
      'error',
      error: 'Сначала отправьте связанную карточку товара.',
    );
    await c.sync(full: false);
    expect(c.outbox.last.status, 'waiting');
    expect(api.committed, isEmpty);
    await store.mark(rows.first.sequence, 'queued');
    await c.sync(full: false);
    expect(c.outbox.every((r) => r.status == 'done'), isTrue);
    expect(api.committed.length, 2);
  });

  test('dependency resolves across amended UUID aliases and preserves local photographs', () async {
    final store = Store(NativeDatabase.memory());
    final api = RevisionApi();
    final c = await fixtures.controller(store, api, files);
    addTearDown(() async {
      c.dispose();
      await store.close();
    });
    final photo = await File('${files.path}/capture.jpg')
        .writeAsBytes([3, 2, 1]);
    await store.enqueue(c.scope, 'new-parent', 'part', {
      'barcode': '999',
    }, photoPath: photo.path);
    await store.put(c.scope, 'aliases', 'old-parent', {'id': 'new-parent'});
    await store.enqueue(c.scope, 'operation', 'operation', {
      'lines': [
        {'part_id': 'local:old-parent', 'quantity': '5'},
      ],
    });
    await c.sync(full: false);
    final parent = jsonDecode(c.outbox.first.result!) as Map;
    expect(
      (await c.resolvePayload({'part_id': 'local:old-parent'}))['part_id'],
      parent['id'],
    );
    expect(c.queueAliases['old-parent'], 'new-parent');
    expect(c.outbox.last.status, 'done');
    expect(api.uploads, 1);
    expect(await photo.exists(), isTrue);
  });

  test('background settings are per-account, persisted and pause foreground checks', () async {
    final store = Store(NativeDatabase.memory());
    final api = RevisionApi();
    final c = await fixtures.controller(store, api, files);
    addTearDown(() async {
      c.dispose();
      await store.close();
    });
    final scheduled = <String>[];
    c.configureBackground = (enabled, minutes) async {
      scheduled.add('$enabled:$minutes');
    };
    await c.setAutoRefresh(true, 60);
    await c.reload();
    expect(c.backgroundMinutes, 60);
    expect(scheduled, ['true:60']);
    await expectLater(c.setAutoRefresh(true, 1), throwsA(isA<ApiError>()));
    c.foregroundActive = false;
    await c.automaticSync();
    expect(api.bodies, isEmpty);
    c.foregroundActive = true;
    await c.automaticSync();
    expect(api.bodies.length, 1);
    await c.setAutoRefresh(false, 60);
    await c.automaticSync();
    expect(api.bodies.length, 1);
    c.scope = 'different-account';
    await c.reload();
    expect(c.backgroundMinutes, 15);
    expect(c.autoRefresh, isTrue);
  });
}
