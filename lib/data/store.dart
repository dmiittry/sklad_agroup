import 'dart:convert';

import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';
import 'package:path_provider/path_provider.dart';
part 'store.g.dart';

class Records extends Table {
  TextColumn get scope => text()();
  TextColumn get dataset => text()();
  TextColumn get key => text()();
  TextColumn get data => text()();
  @override
  Set<Column> get primaryKey => {scope, dataset, key};
}

class Outbox extends Table {
  IntColumn get sequence => integer().autoIncrement()();
  TextColumn get scope => text()();
  TextColumn get commandId => text().unique()();
  TextColumn get action => text()();
  TextColumn get payload => text()();
  TextColumn get status => text().withDefault(const Constant('queued'))();
  TextColumn get error => text().nullable()();
  TextColumn get result => text().nullable()();
  TextColumn get photoPath => text().nullable()();
  DateTimeColumn get createdAt => dateTime()();
}

@DriftDatabase(tables: [Records, Outbox])
class Store extends _$Store {
  Store([QueryExecutor? executor])
    : super(
        executor ??
            driftDatabase(
              name: 'agroup_storekeeper_v1',
              native: const DriftNativeOptions(
                databaseDirectory: getApplicationSupportDirectory,
              ),
            ),
      );
  @override
  int get schemaVersion => 1;
  @override
  MigrationStrategy get migration => MigrationStrategy(
    beforeOpen: (_) async => customStatement('PRAGMA busy_timeout = 5000'),
  );

  Future<List<Map<String, dynamic>>> rows(String scope, String dataset) async =>
      (await (select(records)..where(
                (r) => r.scope.equals(scope) & r.dataset.equals(dataset),
              ))
              .get())
          .map((r) => Map<String, dynamic>.from(jsonDecode(r.data) as Map))
          .toList();
  Future<Map<String, dynamic>?> row(
    String scope,
    String dataset,
    String key,
  ) async {
    final r =
        await (select(records)..where(
              (r) =>
                  r.scope.equals(scope) &
                  r.dataset.equals(dataset) &
                  r.key.equals(key),
            ))
            .getSingleOrNull();
    return r == null
        ? null
        : Map<String, dynamic>.from(jsonDecode(r.data) as Map);
  }

  Future<void> put(
    String scope,
    String dataset,
    String key,
    Map<String, dynamic> value,
  ) async {
    await into(records).insertOnConflictUpdate(
      RecordsCompanion.insert(
        scope: scope,
        dataset: dataset,
        key: key,
        data: jsonEncode(value),
      ),
    );
  }

  Future<void> remove(String scope, String dataset, String key) async {
    await (delete(records)..where(
          (r) =>
              r.scope.equals(scope) &
              r.dataset.equals(dataset) &
              r.key.equals(key),
        ))
        .go();
  }

  Future<List<OutboxData>> queue(String scope) =>
      (select(outbox)
            ..where((r) => r.scope.equals(scope))
            ..orderBy([(r) => OrderingTerm.asc(r.sequence)]))
          .get();

  Future<Map<String, String>> aliases(String scope) async {
    final values = await (select(
      records,
    )..where((r) => r.scope.equals(scope) & r.dataset.equals('aliases'))).get();
    return {
      for (final row in values)
        row.key: '${(jsonDecode(row.data) as Map)['id']}',
    };
  }

  Future<bool> acquireSyncLease(
    String scope,
    String owner,
    DateTime now,
  ) async {
    final until = now.add(const Duration(minutes: 2)).millisecondsSinceEpoch;
    final changed = await customUpdate(
      '''
      INSERT INTO records (scope, dataset, "key", data) VALUES (?, 'locks', 'sync', ?)
      ON CONFLICT(scope, dataset, "key") DO UPDATE SET data = excluded.data
      WHERE CAST(json_extract(records.data, '\$.until') AS INTEGER) <= ?
    ''',
      variables: [
        Variable(scope),
        Variable(jsonEncode({'owner': owner, 'until': until})),
        Variable(now.millisecondsSinceEpoch),
      ],
      updates: {records},
    );
    return changed == 1;
  }

  Future<bool> renewSyncLease(String scope, String owner, DateTime now) async =>
      await customUpdate(
        '''UPDATE records SET data = ?
      WHERE scope = ? AND dataset = 'locks' AND "key" = 'sync'
      AND json_extract(data, '\$.owner') = ?''',
        variables: [
          Variable(
            jsonEncode({
              'owner': owner,
              'until': now
                  .add(const Duration(minutes: 2))
                  .millisecondsSinceEpoch,
            }),
          ),
          Variable(scope),
          Variable(owner),
        ],
        updates: {records},
      ) ==
      1;

  Future<void> releaseSyncLease(String scope, String owner) async {
    await customUpdate(
      '''DELETE FROM records WHERE scope = ? AND dataset = 'locks'
      AND "key" = 'sync' AND json_extract(data, '\$.owner') = ?''',
      variables: [Variable(scope), Variable(owner)],
      updates: {records},
    );
  }

  Future<void> enqueue(
    String scope,
    String id,
    String action,
    Map<String, dynamic> payload, {
    String? photoPath,
  }) async {
    await into(outbox).insert(
      OutboxCompanion.insert(
        scope: scope,
        commandId: id,
        action: action,
        payload: jsonEncode(payload),
        photoPath: Value(photoPath),
        createdAt: DateTime.now().toUtc(),
      ),
    );
  }

  Future<void> mark(
    int sequence,
    String status, {
    String? error,
    Map<String, dynamic>? result,
  }) async {
    final values = OutboxCompanion(
      status: Value(status),
      error: Value(error),
      result: result == null ? const Value.absent() : Value(jsonEncode(result)),
    );
    await (update(
      outbox,
    )..where((r) => r.sequence.equals(sequence))).write(values);
  }

  Future<void> amend(
    int sequence,
    Map<String, dynamic> payload,
    String newId, {
    String? photoPath,
  }) async {
    await (update(outbox)..where((r) => r.sequence.equals(sequence))).write(
      OutboxCompanion(
        commandId: Value(newId),
        payload: Value(jsonEncode(payload)),
        status: const Value('queued'),
        error: const Value(null),
        result: const Value(null),
        photoPath: Value(photoPath),
      ),
    );
  }

  Future<void> replaceSnapshot(
    String scope,
    Map<String, List<Map<String, dynamic>>> datasets,
    String syncedAt, {
    String? revision,
  }) => transaction(() async {
    for (final entry in datasets.entries) {
      await (delete(records)
            ..where((r) => r.scope.equals(scope) & r.dataset.equals(entry.key)))
          .go();
      await batch(
        (b) => b.insertAll(
          records,
          entry.value
              .map(
                (r) => RecordsCompanion.insert(
                  scope: scope,
                  dataset: entry.key,
                  key: '${r['id']}',
                  data: jsonEncode(r),
                ),
              )
              .toList(),
        ),
      );
    }
    await put(scope, 'settings', 'sync', {
      'at': syncedAt,
      'revision': revision,
    });
  });

  Future<void> replaceOperationSnapshot(
    String scope,
    Map<String, List<Map<String, dynamic>>> datasets,
    String kind,
    int warehouse,
    String syncedAt,
  ) => transaction(() async {
    const scoped = {'stock', 'purchases', 'locations', 'operations'};
    for (final entry in datasets.entries) {
      final previous = await rows(scope, entry.key);
      if (scoped.contains(entry.key)) {
        if (entry.value.any((row) => row['warehouse_id'] != warehouse)) {
          throw const FormatException('Сайт вернул данные другого склада.');
        }
        // Заменяем выбранный склад, оставляя кеш остальных складов.
        final keys = previous
            .where((row) => row['warehouse_id'] == warehouse)
            .map((row) => '${row['id']}')
            .toList();
        for (var start = 0; start < keys.length; start += 400) {
          final end = start + 400 < keys.length ? start + 400 : keys.length;
          await (delete(records)..where(
                (r) =>
                    r.scope.equals(scope) &
                    r.dataset.equals(entry.key) &
                    r.key.isIn(keys.sublist(start, end)),
              ))
              .go();
        }
      } else if (entry.key == 'repairs') {
        await (delete(records)..where(
              (r) => r.scope.equals(scope) & r.dataset.equals('repairs'),
            ))
            .go();
      }
      final priorParts = entry.key == 'parts'
          ? {for (final row in previous) '${row['id']}': row}
          : <String, Map<String, dynamic>>{};
      // Частичное обновление не передаёт фото; сохраняем его метаданные,
      // дополняя карточку полученными полями. Пакетная запись ускоряет SQLite.
      await batch(
        (b) => b.insertAllOnConflictUpdate(records, [
          for (final row in entry.value)
            RecordsCompanion.insert(
              scope: scope,
              dataset: entry.key,
              key: '${row['id']}',
              data: jsonEncode({...?priorParts['${row['id']}'], ...row}),
            ),
        ]),
      );
    }
    await put(scope, 'settings', 'operation:$kind:$warehouse', {
      'at': syncedAt,
    });
    // Частично обновлённый кеш уже не является прежним полным снимком.
    // Например, имя склада могли изменить, а затем вернуть на сайте.
    final full = await row(scope, 'settings', 'sync');
    if (full != null) {
      await put(scope, 'settings', 'sync', {...full, 'revision': null});
    }
  });
}
