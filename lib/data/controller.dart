import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

import 'api.dart';
import 'store.dart';
import 'operation_notices.dart';

class WarehouseController extends ChangeNotifier {
  WarehouseController(this.store);
  final Store store;
  final FlutterSecureStorage secure = const FlutterSecureStorage();
  WarehouseApi? api;
  Map<String, dynamic>? session;
  String scope = '';
  String notice = '';
  String progress = '';
  bool online = false;
  bool syncing = false;
  bool authRequired = false;
  Timer? timer;
  Timer? refreshTimer;
  Timer? _leaseTimer;
  String? _leaseOwner;
  bool _leaseLost = false;
  bool foregroundActive = true;
  bool autoRefresh = true;
  int backgroundMinutes = 15;
  String? backgroundIssue;
  Future<bool> Function(Map<String, dynamic> event)? notificationSink;
  Future<bool> Function()? requestNotificationPermission;
  Future<void> Function(bool enabled, int minutes)? configureBackground;
  String? lastSync;
  String? lastCheck;
  String? snapshotRevision;
  int? primaryWarehouseId;
  Map<String, List<Map<String, dynamic>>> data = {};
  List<OutboxData> outbox = [];
  Map<String, String> queueAliases = {};
  Directory? files;

  bool get signedIn => session != null && !authRequired;
  int get waiting => outbox.where((r) => r.status != 'done').length;
  Map<String, dynamic> get profile =>
      Map<String, dynamic>.from(session?['profile'] as Map? ?? {});
  bool get validOffline =>
      session != null &&
      DateTime.parse(session!['expires_at'] as String).isAfter(DateTime.now());
  List<Map<String, dynamic>> rows(String dataset) => data[dataset] ?? [];

  int? get defaultWarehouseId {
    final warehouses = rows('warehouses');
    if (primaryWarehouseId != null) {
      return warehouses.any((w) => w['id'] == primaryWarehouseId)
          ? primaryWarehouseId
          : null;
    }
    return warehouses.firstOrNull?['id'] as int?;
  }

  Future<void> setPrimaryWarehouse(int? id) async {
    if (id != null && !rows('warehouses').any((w) => w['id'] == id)) {
      throw const ApiError(0, 'Выберите склад из загруженного справочника.');
    }
    final owner = scope;
    await store.put(owner, 'settings', 'preferences', {'warehouse_id': id});
    if (scope != owner) return;
    primaryWarehouseId = id;
    notifyListeners();
  }

  double localRemaining(Map<String, dynamic> row, String kind, int warehouse) {
    var result =
        double.tryParse(
          '${row[kind == 'receipt' ? 'remaining' : 'available']}',
        ) ??
        0;
    final known = rows('operations').map((o) => o['client_id']).toSet();
    for (final command in outbox.where(
      (c) => c.action == 'operation' && !known.contains(c.commandId),
    )) {
      final op = jsonDecode(command.payload) as Map;
      if (op['kind'] != kind || op['warehouse_id'] != warehouse) continue;
      for (final line in op['lines'] as List) {
        final matches = kind == 'receipt'
            ? line['purchase_line_id'] == row['id']
            : line['part_id'] == row['part_id'] &&
                  line['container'] == row['container'] &&
                  line['storage_location'] == row['storage_location'] &&
                  line['quality'] == row['quality'];
        if (matches) result -= double.tryParse('${line['quantity']}') ?? 0;
      }
    }
    return result < 0 ? 0 : result;
  }

  Future<void> initialize({bool background = false}) async {
    files = await getApplicationSupportDirectory();
    final saved = await secure.read(key: 'warehouse_session');
    if (saved != null) {
      session = Map<String, dynamic>.from(jsonDecode(saved) as Map);
      await activate();
      if (!validOffline) {
        authRequired = true;
        notice = 'Сессия завершена. Войдите с подключением к сайту.';
      }
    }
    if (!background) {
      timer = Timer.periodic(const Duration(seconds: 20), (_) {
        if (foregroundActive &&
            signedIn &&
            !syncing &&
            outbox.any(
              (r) =>
                  r.status != 'done' &&
                  (r.status != 'error' ||
                      r.error ==
                          'Сначала отправьте связанную карточку товара.'),
            )) {
          unawaited(sync(full: false));
        }
      });
      refreshTimer = Timer.periodic(
        const Duration(minutes: 1),
        (_) => unawaited(automaticSync()),
      );
      await scheduleBackground(signedIn && autoRefresh, backgroundMinutes);
      if (signedIn) unawaited(automaticSync());
    }
    notifyListeners();
  }

  Future<void> automaticSync() async {
    if (foregroundActive && autoRefresh && signedIn) {
      await sync(full: true, conditional: true);
    }
  }

  Future<void> scheduleBackground(bool enabled, int minutes) async {
    try {
      await configureBackground?.call(enabled, minutes);
      backgroundIssue = null;
    } catch (_) {
      backgroundIssue =
          'Не удалось включить фоновое обновление. '
          'Откройте настройки и повторите включение. Обновление в приложении работает.';
    }
  }

  void setForeground(bool active) {
    foregroundActive = active;
    if (active && signedIn) unawaited(resume());
  }

  Future<void> resume() async {
    if (syncing) return;
    await reload(); // Фоновая задача могла обновить SQLite и очередь.
    await automaticSync();
  }

  Future<void> setAutoRefresh(bool enabled, int minutes) async {
    if (minutes < 15 || minutes > 60) {
      throw const ApiError(0, 'Интервал фона: от 15 до 60 минут.');
    }
    await configureBackground?.call(signedIn && enabled, minutes);
    backgroundIssue = null;
    await store.put(scope, 'settings', 'auto_refresh', {
      'enabled': enabled,
      'minutes': minutes,
    });
    autoRefresh = enabled;
    backgroundMinutes = minutes;
    notifyListeners();
  }

  Future<bool> beginSynchronization() async {
    if (syncing || !signedIn) return false;
    if (!validOffline) {
      authRequired = true;
      notice = 'Сессия завершена. Локальные записи сохранены; войдите снова.';
      notifyListeners();
      return false;
    }
    syncing = true;
    final owner = const Uuid().v4();
    final activeScope = scope;
    try {
      if (!await store.acquireSyncLease(activeScope, owner, DateTime.now())) {
        syncing = false;
        notice =
            'Обновление уже выполняется в фоне. Локальные записи сохранены.';
        notifyListeners();
        return false;
      }
    } catch (e) {
      syncing = false;
      reportSyncFailure(e);
      notifyListeners();
      return false;
    }
    _leaseOwner = owner;
    _leaseLost = false;
    _leaseTimer = Timer.periodic(const Duration(seconds: 30), (_) {
      unawaited(() async {
        try {
          if (!await store.renewSyncLease(activeScope, owner, DateTime.now())) {
            _leaseLost = true;
          }
        } catch (_) {
          _leaseLost = true;
        }
      }());
    });
    return true;
  }

  Future<void> checkLease() async {
    final owner = _leaseOwner;
    if (_leaseLost ||
        owner == null ||
        !await store.renewSyncLease(scope, owner, DateTime.now())) {
      throw const ApiError(
        409,
        'Синхронизация остановлена; локальные записи сохранены.',
      );
    }
  }

  Future<void> endSynchronization(String activeScope) async {
    final owner = _leaseOwner;
    try {
      if (scope == activeScope) {
        await deliverNotifications();
        await reload();
      }
    } finally {
      _leaseTimer?.cancel();
      _leaseOwner = null;
      if (owner != null) await store.releaseSyncLease(activeScope, owner);
      syncing = false;
      progress = '';
      notifyListeners();
    }
  }

  Future<void> deliverNotifications() async {
    final target = scope;
    if (notificationSink == null || !signedIn) return;
    for (final event in await store.rows(target, 'notifications')) {
      if (scope != target || !signedIn) return;
      if (event['delivered'] == true) continue;
      try {
        if (await notificationSink!(event)) {
          final current = await store.row(
            target,
            'notifications',
            '${event['id']}',
          );
          if (current != null) {
            await store.put(target, 'notifications', '${event['id']}', {
              ...current,
              'delivered': true,
            });
          }
        }
      } catch (_) {
        // Отказ Android не отменяет загруженный снимок и сообщение в журнале.
      }
    }
  }

  Future<void> enableDocumentNotifications() async {
    final owner = scope;
    final request = requestNotificationPermission;
    if (request == null || !signedIn) return;
    if ((await store.row(
          owner,
          'settings',
          'notification_permission',
        ))?['asked'] ==
        true) {
      return;
    }
    try {
      if (scope != owner) return;
      await store.put(owner, 'settings', 'notification_permission', {
        'asked': true,
      });
      await request();
    } catch (_) {
      // Сообщения остаются в журнале даже без системного разрешения Android.
    }
  }

  Future<void> markNotificationRead(Map<String, dynamic> event) async {
    await store.transaction(() async {
      final current = await store.row(scope, 'notifications', '${event['id']}');
      if (current != null) {
        await store.put(scope, 'notifications', '${event['id']}', {
          ...current,
          'read': true,
        });
      }
    });
    await reload();
  }

  Future<T> editUnderLease<T>(Future<T> Function() edit) async {
    final owner = const Uuid().v4();
    if (syncing ||
        !await store.acquireSyncLease(scope, owner, DateTime.now())) {
      throw const ApiError(
        409,
        'Дождитесь завершения синхронизации и повторите исправление.',
      );
    }
    final activeScope = scope;
    try {
      return await edit();
    } finally {
      await store.releaseSyncLease(activeScope, owner);
    }
  }

  Future<void> amendQueued(OutboxData row, Map<String, dynamic> payload) async {
    await editUnderLease(() async {
      final fresh = (await store.queue(scope))
          .where((r) => r.sequence == row.sequence)
          .firstOrNull;
      if (fresh == null ||
          fresh.commandId != row.commandId ||
          fresh.result != null ||
          fresh.status == 'done') {
        throw const ApiError(
          409,
          'Запись уже изменилась или отправлена. Обновите журнал и откройте её заново.',
        );
      }
      final id = const Uuid().v4();
      await store.transaction(() async {
        if (row.action == 'part') {
          await store.put(scope, 'aliases', row.commandId, {'id': id});
        }
        await store.amend(row.sequence, payload, id, photoPath: row.photoPath);
      });
    });
    await reload();
    unawaited(sync(full: false));
  }

  Future<void> activate() async {
    scope = sha256
        .convert(utf8.encode('${session!['server']}|${profile['user_id']}'))
        .toString();
    api?.close();
    api = HttpWarehouseApi(
      serverUri(session!['server'] as String),
      token: session!['token'] as String,
    );
    await reload();
  }

  Future<void> login(String server, String username, String password) async {
    final base = serverUri(server);
    final client = HttpWarehouseApi(base);
    try {
      final result = await client.json(
        'login/',
        body: {
          'username': username.trim(),
          'password': password,
          'device_name': 'Кладовщик Android',
        },
      );
      session = {...result, 'server': base.toString()};
      authRequired = false;
      await secure.write(key: 'warehouse_session', value: jsonEncode(session));
      await activate();
      online = true;
      await scheduleBackground(autoRefresh, backgroundMinutes);
      notifyListeners();
      unawaited(sync(full: true));
    } finally {
      client.close();
    }
  }

  Future<void> logout() async {
    if (syncing) {
      throw const ApiError(0, 'Дождитесь завершения текущей синхронизации.');
    }
    await configureBackground?.call(false, backgroundMinutes);
    try {
      await api?.json('logout/', body: {});
    } catch (_) {}
    api?.close();
    api = null;
    session = null;
    scope = '';
    data = {};
    outbox = [];
    queueAliases = {};
    lastSync = null;
    lastCheck = null;
    snapshotRevision = null;
    autoRefresh = true;
    backgroundMinutes = 15;
    primaryWarehouseId = null;
    await secure.delete(key: 'warehouse_session');
    notifyListeners();
  }

  Future<void> reload() async {
    await store.transaction(() async {
      for (final name in [
        'parts',
        'units',
        'warehouses',
        'locations',
        'stock',
        'purchases',
        'repairs',
        'operations',
        'notifications',
        'lookup',
      ]) {
        data[name] = await store.rows(scope, name);
      }
      outbox = await store.queue(scope);
      queueAliases = await store.aliases(scope);
      final syncState = await store.row(scope, 'settings', 'sync');
      lastSync = syncState?['at'] as String?;
      snapshotRevision = syncState?['revision'] as String?;
      lastCheck =
          (await store.row(scope, 'settings', 'sync_check'))?['at'] as String?;
      final preferences = await store.row(scope, 'settings', 'auto_refresh');
      autoRefresh = preferences?['enabled'] != false;
      final interval = preferences?['minutes'];
      backgroundMinutes = interval is int && interval >= 15 && interval <= 60
          ? interval
          : 15;
      primaryWarehouseId =
          (await store.row(scope, 'settings', 'preferences'))?['warehouse_id']
              as int?;
    });
    notifyListeners();
  }

  List<Map<String, dynamic>> get catalog =>
      historyCatalog.where((part) => part['deletion_mark'] != true).toList();

  List<Map<String, dynamic>> get historyCatalog {
    final result = {
      for (final part in rows('parts'))
        '${part['id']}': {...part, '_synced': true},
    };
    for (final command in outbox.where((c) => c.action == 'part')) {
      final payload = Map<String, dynamic>.from(
        jsonDecode(command.payload) as Map,
      );
      final ack = command.result == null
          ? null
          : Map<String, dynamic>.from(jsonDecode(command.result!) as Map);
      final key =
          '${ack?['id'] ?? payload['id'] ?? 'local:${command.commandId}'}';
      final prior = result[key] ?? <String, dynamic>{};
      // Дата очередной правки не становится датой создания старого товара.
      // Для новой офлайн-карточки используем первое сохранение очереди.
      final createdAt =
          ack?['created_at'] ??
          prior['created_at'] ??
          (payload['id'] == null
              ? command.createdAt.toUtc().toIso8601String()
              : null);
      if (command.status == 'done' &&
          prior['version'] != null &&
          ack?['version'] != null &&
          !DateTime.parse(prior['version'] as String)
              .isBefore(DateTime.parse(ack!['version'] as String))) {
        prior['created_at'] = createdAt;
        continue;
      }
      result[key] = {
        ...prior,
        ...payload,
        'id': ack?['id'] ?? payload['id'] ?? key,
        'version': ack?['version'] ?? payload['version'],
        'created_at': createdAt,
        'barcodes': {
          ...(prior['barcodes'] as List? ?? []),
          payload['barcode'],
        }.whereType<String>().where((code) => code.trim().isNotEmpty).toList(),
        '_synced': command.status == 'done',
        '_queue': command.sequence,
        '_photo': command.photoPath,
        '_status': command.status,
        '_error': command.error,
      };
      if ('${result[key]!['name'] ?? ''}'.trim().isEmpty) {
        final barcode = '${payload['barcode'] ?? ''}'.trim();
        result[key]!['name'] = barcode.isEmpty
            ? 'Товар без штрихкода'
            : 'Штрихкод $barcode';
      }
    }
    return result.values.toList()..sort((a, b) {
      final aCreated = DateTime.tryParse('${a['created_at'] ?? ''}');
      final bCreated = DateTime.tryParse('${b['created_at'] ?? ''}');
      if (aCreated != null && bCreated != null) {
        final byDate = bCreated.compareTo(aCreated);
        if (byDate != 0) return byDate;
      } else if (aCreated != null || bCreated != null) {
        return aCreated != null ? -1 : 1;
      }
      // Совместимость со старым снимком без дат: новые серверные ID выше.
      final byId = (int.tryParse('${b['id']}') ?? 0).compareTo(
        int.tryParse('${a['id']}') ?? 0,
      );
      if (byId != 0) return byId;
      final byQueue = (b['_queue'] as int? ?? 0).compareTo(
        a['_queue'] as int? ?? 0,
      );
      return byQueue != 0 ? byQueue : '${a['id']}'.compareTo('${b['id']}');
    });
  }

  Map<String, dynamic>? findBarcode(String code) {
    if (code.trim().isEmpty) return null;
    for (final part in catalog) {
      if ((part['barcodes'] as List? ?? []).contains(code.trim())) return part;
    }
    return null;
  }

  Future<String> keepPhoto(String source) async {
    final target = Directory(p.join(files!.path, scope, 'photos'));
    await target.create(recursive: true);
    final bytes = await File(source).readAsBytes();
    if (bytes.length > 10 * 1024 * 1024) {
      throw const ApiError(400, 'Фотография больше 10 МБ.');
    }
    final path = p.join(target.path, sha256.convert(bytes).toString());
    await File(path).writeAsBytes(bytes, flush: true);
    return path;
  }

  String photoPath(Map<String, dynamic> part) {
    if (part['_photo'] != null) return part['_photo'] as String;
    final info = part['photo'];
    if (info is Map && info['hash'] != null) {
      return p.join(files!.path, scope, 'photos', info['hash'] as String);
    }
    return '';
  }

  Future<void> savePart(
    Map<String, dynamic> values, {
    String? photo,
    int? amendSequence,
  }) async {
    if (!signedIn || !validOffline) {
      throw const ApiError(401, 'Сессия завершена. Войдите снова.');
    }
    final id = const Uuid().v4();
    final storedPhoto = photo == null ? null : await keepPhoto(photo);
    if (amendSequence != null) {
      final command = outbox.firstWhere((c) => c.sequence == amendSequence);
      if (syncing || command.result != null || command.status == 'done') {
        throw const ApiError(
          409,
          'Запись уже отправлена. Обновите каталог и откройте карточку заново.',
        );
      }
      await editUnderLease(
        () => store.transaction(() async {
          final fresh = (await store.queue(scope))
              .firstWhere((r) => r.sequence == amendSequence);
          if (fresh.commandId != command.commandId ||
              fresh.result != null ||
              fresh.status == 'done') {
            throw const ApiError(
              409,
              'Карточка уже отправлена. Обновите каталог и откройте её заново.',
            );
          }
          await store.put(scope, 'aliases', command.commandId, {'id': id});
          await store.amend(
            amendSequence,
            values,
            id,
            photoPath: storedPhoto ?? command.photoPath,
          );
        }),
      );
    } else {
      await store.enqueue(scope, id, 'part', values, photoPath: storedPhoto);
    }
    await reload();
    unawaited(sync(full: false));
  }

  Future<void> saveOperation(
    Map<String, dynamic> payload, {
    String? draftKey,
  }) async {
    if (!signedIn || !validOffline) {
      throw const ApiError(401, 'Сессия завершена. Войдите снова.');
    }
    await store.transaction(() async {
      await store.enqueue(scope, const Uuid().v4(), 'operation', payload);
      if (draftKey != null) await store.remove(scope, 'drafts', draftKey);
    });
    await reload();
    unawaited(sync(full: false));
  }

  Future<void> saveReview(
    Map<String, dynamic> payload, {
    OutboxData? amend,
  }) async {
    if (!signedIn || !validOffline) {
      throw const ApiError(401, 'Сессия завершена. Войдите снова.');
    }
    await editUnderLease(
      () => store.transaction(() async {
        final current = await store.row(
          scope,
          'operations',
          '${payload['operation_id']}',
        );
        if (current == null ||
            current['created_by'] != profile['user_id'] ||
            (current['review'] as Map?)?['status'] != 'correction' ||
            current['version'] != payload['version']) {
          throw const ApiError(
            409,
            'Документ изменился. Обновите журнал и откройте его заново.',
          );
        }
        final pending = (await store.queue(scope))
            .where(
              (r) =>
                  r.action == 'balance_review' &&
                  r.status != 'done' &&
                  (jsonDecode(r.payload) as Map)['operation_id'] ==
                      payload['operation_id'],
            )
            .toList();
        if (amend == null && pending.isNotEmpty) {
          throw const ApiError(
            409,
            'Исправление уже находится в очереди. Откройте его в журнале.',
          );
        }
        final id = const Uuid().v4();
        if (amend != null) {
          if (!pending.any(
            (r) =>
                r.sequence == amend.sequence &&
                r.commandId == amend.commandId &&
                r.result == null,
          )) {
            throw const ApiError(
              409,
              'Запись уже отправлена или изменена. Обновите журнал.',
            );
          }
          await store.amend(amend.sequence, payload, id);
        } else {
          await store.enqueue(scope, id, 'balance_review', payload);
        }
        await store.remove(
          scope,
          'review_drafts',
          '${payload['operation_id']}:${payload['version']}',
        );
      }),
    );
    await reload();
    unawaited(sync(full: false));
  }

  /// Подтверждение доставки сразу обновляет журнал, даже без полной загрузки базы.
  Future<void> acceptReviewResult(Map<String, dynamic> result) =>
      store.transaction(() async {
        final current = await store.row(scope, 'operations', '${result['id']}');
        if (current == null ||
            result['version'] is! int ||
            result['lines'] is! List ||
            result['kind'] != 'balance' ||
            result['warehouse_id'] != current['warehouse_id'] ||
            (current['version'] as int) >= (result['version'] as int)) {
          return;
        }
        await store.put(scope, 'operations', '${result['id']}', result);
        await recordOperationNotices(
          store,
          scope,
          profile['user_id'],
          [current],
          [result],
        );
      });

  /// Карточка и итоговый остаток попадают в очередь одной транзакцией.
  Future<void> saveEntry(
    Map<String, dynamic> partValues,
    Map<String, dynamic> position, {
    Object? boundPartId,
    String? photo,
  }) async {
    if (!signedIn || !validOffline) {
      throw const ApiError(401, 'Сессия завершена. Войдите снова.');
    }
    if (lastSync == null) {
      throw const ApiError(
        409,
        'Сначала выполните полную синхронизацию в настройках.',
      );
    }
    final barcode = '${partValues['barcode'] ?? ''}'.trim();
    final known = findBarcode(barcode);
    if (known != null && boundPartId != known['id']) {
      throw const ApiError(
        409,
        'Штрихкод уже связан с товаром. Отсканируйте его заново.',
      );
    }
    if (boundPartId != null &&
        rows('parts').any(
          (part) => part['id'] == boundPartId && part['deletion_mark'] == true,
        )) {
      throw StateError(
        'Карточка помечена на удаление. Выберите действующую запчасть. Черновик сохранён.',
      );
    }
    final boundPart = catalog
        .where((row) => row['id'] == boundPartId)
        .firstOrNull;
    final articleChanged =
        boundPartId != null &&
        partValues.containsKey('article') &&
        '${partValues['article'] ?? ''}'.trim() !=
            '${boundPart?['article'] ?? ''}'.trim();
    final requiresPart =
        boundPartId == null ||
        articleChanged ||
        (barcode.isNotEmpty && known == null) ||
        photo != null;
    final partCommand = const Uuid().v4();
    final reference = requiresPart ? 'local:$partCommand' : boundPartId;
    bool samePosition(Map row) =>
        row['part_id'] == boundPartId &&
        row['container'] == position['container'] &&
        row['storage_location'] == position['storage_location'] &&
        row['quality'] == position['quality'];
    for (final op in [
      ...rows('operations'),
      ...outbox
          .where(
            (r) =>
                r.action == 'operation' &&
                !rows('operations').any((op) => op['client_id'] == r.commandId),
          )
          .map(
            (r) => {
              ...Map<String, dynamic>.from(jsonDecode(r.payload) as Map),
              'status': 'submitted',
            },
          ),
    ]) {
      if (boundPartId != null &&
          op['warehouse_id'] == position['warehouse_id'] &&
          ['balance', 'inventory'].contains(op['kind']) &&
          op['status'] == 'submitted' &&
          (op['lines'] as List).any((row) => samePosition(row as Map))) {
        throw const ApiError(
          409,
          'По этой позиции уже есть пересчёт. Дождитесь подтверждения механиком и обновите базу.',
        );
      }
    }
    final storedPhoto = photo == null ? null : await keepPhoto(photo);
    await store.transaction(() async {
      if (requiresPart) {
        await store.enqueue(
          scope,
          partCommand,
          'part',
          boundPartId == null
              ? partValues
              : {
                  'id': boundPartId,
                  'version': partValues['version'],
                  'barcode': barcode,
                  if (articleChanged)
                    'article': '${partValues['article'] ?? ''}'.trim(),
                },
          photoPath: storedPhoto,
        );
      }
      await store.enqueue(scope, const Uuid().v4(), 'operation', {
        'kind': 'balance',
        'warehouse_id': position['warehouse_id'],
        'occurred_at': DateTime.now().toUtc().toIso8601String(),
        'comment': 'Ввод итогового остатка со сканера',
        'lines': [
          {
            for (final key in [
              'container',
              'storage_location',
              'quality',
              'quantity',
              'stock_fingerprint',
              'expected_quantity',
            ])
              key: position[key],
            'part_id': reference,
          },
        ],
      });
      await store.remove(scope, 'drafts', 'entry');
    });
    await reload();
    unawaited(sync(full: false));
  }

  Future<void> saveLocation(
    int warehouse,
    String container,
    String name,
  ) async {
    if (!signedIn || !validOffline) {
      throw const ApiError(401, 'Сессия завершена. Войдите снова.');
    }
    await store.enqueue(scope, const Uuid().v4(), 'location', {
      'warehouse_id': warehouse,
      'container': container,
      'name': name,
    });
    await reload();
    unawaited(sync(full: false));
  }

  List<Map<String, dynamic>> get locations {
    final result = [...rows('locations')];
    for (final c in outbox.where(
      (r) => r.action == 'location' && r.status != 'done',
    )) {
      result.add({
        ...Map<String, dynamic>.from(jsonDecode(c.payload) as Map),
        'id': 'local:${c.commandId}',
      });
    }
    return result;
  }

  Future<Map<String, dynamic>> resolvePayload(
    Map<String, dynamic> payload,
  ) async {
    Future<dynamic> resolve(dynamic value) async {
      if (value is String && value.startsWith('local:')) {
        var id = value.substring(6);
        for (var i = 0; i < 10; i++) {
          final alias = await store.row(scope, 'aliases', id);
          if (alias == null) break;
          id = alias['id'] as String;
        }
        final dependency = outbox
            .where((r) => r.commandId == id && r.status == 'done')
            .firstOrNull;
        if (dependency?.result == null) {
          throw DependencyPending(id);
        }
        return (jsonDecode(dependency!.result!) as Map)['id'];
      }
      if (value is Map) {
        return {
          for (final e in value.entries) '${e.key}': await resolve(e.value),
        };
      }
      if (value is List) return [for (final item in value) await resolve(item)];
      return value;
    }

    return Map<String, dynamic>.from(await resolve(payload) as Map);
  }

  Future<void> retry(OutboxData command) async {
    await editUnderLease(() async {
      final fresh = (await store.queue(scope))
          .where((r) => r.sequence == command.sequence)
          .firstOrNull;
      if (fresh == null ||
          fresh.commandId != command.commandId ||
          fresh.status == 'done') {
        throw const ApiError(
          409,
          'Запись уже отправлена или изменена. Обновите журнал.',
        );
      }
      await store.mark(
        fresh.sequence,
        fresh.result == null ? 'queued' : 'photo',
      );
    });
    await reload();
    await sync(full: false);
  }

  Future<void> retryPhoto(OutboxData command, String version) async {
    await editUnderLease(() async {
      final fresh = (await store.queue(scope))
          .where((r) => r.sequence == command.sequence)
          .firstOrNull;
      if (fresh == null ||
          fresh.commandId != command.commandId ||
          fresh.status == 'done' ||
          fresh.result == null) {
        throw const ApiError(
          409,
          'Запись уже отправлена или изменена. Обновите журнал.',
        );
      }
      await store.mark(
        fresh.sequence,
        'photo',
        result: {
          ...Map<String, dynamic>.from(jsonDecode(fresh.result!) as Map),
          'version': version,
        },
      );
    });
    await reload();
    await sync(full: false);
  }

  Future<void> sync({required bool full, bool conditional = false}) async {
    if (!await beginSynchronization()) return;
    progress = 'Соединение с сайтом';
    final activeScope = scope;
    try {
      await api!.json('profile/');
      online = true;
      notice = '';
      outbox = await store.queue(scope);
      for (final command in await store.queue(scope)) {
        await checkLease();
        if (command.status == 'done' ||
            (command.status == 'error' &&
                command.error !=
                    'Сначала отправьте связанную карточку товара.')) {
          continue;
        }
        progress = 'Отправка записи ${command.sequence}';
        notifyListeners();
        try {
          final payload = await resolvePayload(
            Map<String, dynamic>.from(jsonDecode(command.payload) as Map),
          );
          var result = command.result == null
              ? null
              : Map<String, dynamic>.from(jsonDecode(command.result!) as Map);
          if (result == null) {
            final response = await api!.json(
              'commands/',
              body: {
                'client_id': command.commandId,
                'action': command.action,
                'payload': payload,
              },
            );
            result = Map<String, dynamic>.from(response['result'] as Map);
            await checkLease();
            // Ответ записывается до загрузки фото: перезапуск не создаст карточку повторно.
            await store.mark(
              command.sequence,
              command.photoPath == null ? 'done' : 'photo',
              result: result,
            );
          }
          if (command.photoPath != null) {
            final uploaded = await api!.upload(
              result['id'] as int,
              result['version'] as String,
              command.photoPath!,
            );
            result = {...result, ...uploaded};
          }
          await checkLease();
          await store.mark(command.sequence, 'done', result: result);
          if (command.action == 'balance_review') {
            await acceptReviewResult(result);
          }
          outbox = await store.queue(scope);
        } on DependencyPending catch (e) {
          await checkLease();
          await store.mark(command.sequence, 'waiting', error: e.message);
          outbox = await store.queue(scope);
        } on ApiError catch (e) {
          if (e.status == 401 ||
              e.status == 403 ||
              e.status == 0 ||
              e.status >= 500) {
            rethrow;
          }
          await checkLease();
          await store.mark(command.sequence, 'error', error: e.message);
          outbox = await store.queue(scope);
        }
      }
      if (full) {
        progress = 'Создание снимка сайта';
        notifyListeners();
        final knownRevision = conditional ? snapshotRevision : null;
        final manifest = await api!.json(
          'snapshot/',
          body: {'known_revision': ?knownRevision},
        );
        if (manifest['unchanged'] == true) {
          if (knownRevision == null || manifest['revision'] != knownRevision) {
            throw const ApiError(
              0,
              'Сайт вернул неверную версию базы. Повторите полную синхронизацию.',
            );
          }
          await checkLease();
          await store.put(scope, 'settings', 'sync_check', {
            'at': DateTime.now().toUtc().toIso8601String(),
            'changed': false,
          });
          notice = 'Проверено: новых данных на сайте нет.';
          return;
        }
        final staged = <String, List<Map<String, dynamic>>>{};
        for (final name in (manifest['datasets'] as Map).keys.cast<String>()) {
          await checkLease();
          staged[name] = [];
          final expected = (manifest['datasets'] as Map)[name] as int;
          if (expected < 0) {
            throw const FormatException('Неверное количество позиций.');
          }
          if (expected == 0) continue;
          int? offset = 0;
          do {
            progress =
                'Загрузка: $name (${staged[name]!.length}/${(manifest['datasets'] as Map)[name]})';
            notifyListeners();
            final page = await api!.json(
              'snapshot/${manifest['id']}/$name/?offset=$offset',
            );
            staged[name]!.addAll(
              (page['results'] as List).map(
                (r) => Map<String, dynamic>.from(r as Map),
              ),
            );
            final next = page['next_offset'] as int?;
            if ((next != null && next <= offset!) ||
                staged[name]!.length > expected) {
              throw const FormatException('Сайт вернул неверную страницу.');
            }
            offset = next;
          } while (offset != null);
          if (staged[name]!.length != expected ||
              staged[name]!.map((row) => row['id']).toSet().length !=
                  expected) {
            throw const FormatException('База загружена не полностью.');
          }
        }
        final photoRows = staged['parts'] ?? [];
        var n = 0;
        for (final part in photoRows) {
          await checkLease();
          n++;
          final info = part['photo'];
          if (info is! Map) continue;
          if (info['error'] != null) {
            throw ApiError(409, '${part['name']}: ${info['error']}');
          }
          final hash = info['hash'] as String;
          if (!RegExp(r'^[a-f0-9]{64}$').hasMatch(hash)) {
            throw const ApiError(
              0,
              'Некорректная контрольная сумма фотографии.',
            );
          }
          final path = p.join(files!.path, scope, 'photos', hash);
          final file = File(path);
          if (await file.exists() &&
              sha256.convert(await file.readAsBytes()).toString() == hash) {
            continue;
          }
          progress = 'Фотографии: $n/${photoRows.length}';
          notifyListeners();
          final bytes = await api!.photo('${info['path']}?hash=$hash');
          if (sha256.convert(bytes).toString() != hash) {
            throw const ApiError(
              0,
              'Фотография загружена не полностью. Повторите синхронизацию.',
            );
          }
          await file.parent.create(recursive: true);
          await file.writeAsBytes(bytes, flush: true);
        }
        if (scope != activeScope) return;
        await checkLease();
        await store.transaction(() async {
          final prior = await store.rows(scope, 'operations');
          await store.replaceSnapshot(
            scope,
            staged,
            manifest['created_at'] as String,
            revision: manifest['revision'] as String?,
          );
          await recordOperationNotices(
            store,
            scope,
            profile['user_id'],
            prior,
            staged['operations'] ?? [],
          );
        });
        await store.put(scope, 'settings', 'sync_check', {
          'at': DateTime.now().toUtc().toIso8601String(),
          'changed': true,
        });
        notice = 'База и фотографии полностью сохранены на устройстве.';
      }
    } catch (e) {
      reportSyncFailure(e);
    } finally {
      await endSynchronization(activeScope);
    }
  }

  void reportSyncFailure(Object e) {
    if (e is ApiError) {
      if (e.status == 401 || e.status == 403) {
        authRequired = true;
        notice = e.message;
      } else if (e.status == 0 || e.status >= 500) {
        online = false;
        notice = 'Связь с сайтом недоступна. Продолжайте работу — записи сохраняются на устройстве.';
      } else {
        notice = e.message;
      }
    } else if (e is SocketException) {
      online = false;
      notice =
          'Нет интернета. Продолжайте работу — всё сохраняется на устройстве.';
    } else if (e is TimeoutException) {
      online = false;
      notice = 'Слабая связь. Работа продолжается локально; отправим при восстановлении связи.';
    } else {
      notice = 'Синхронизация не завершена: $e. Локальные данные сохранены.';
    }
  }

  Future<bool> refreshOperation(String kind, int warehouse) async {
    if (syncing || !signedIn) return false;
    if (!validOffline) {
      authRequired = true;
      notice = 'Сессия завершена. Локальные записи сохранены; войдите снова.';
      notifyListeners();
      return false;
    }
    final expectedDatasets = switch (kind) {
      'receipt' => {
        'parts',
        'units',
        'warehouses',
        'operations',
        'purchases',
        'locations',
      },
      'issue' => {
        'parts',
        'units',
        'warehouses',
        'operations',
        'stock',
        'repairs',
      },
      'inventory' => {'parts', 'units', 'warehouses', 'operations', 'stock'},
      'balance' => {
        'parts',
        'units',
        'warehouses',
        'operations',
        'stock',
        'locations',
      },
      _ => throw ArgumentError.value(kind, 'kind'),
    };
    final activeScope = scope;
    if (!await beginSynchronization()) return false;
    progress = 'Обновление позиций выбранного склада';
    notifyListeners();
    try {
      await api!.json('profile/');
      online = true;
      final manifest = await api!.json(
        'snapshot/',
        body: {'mode': kind, 'warehouse_id': warehouse},
      );
      // Старый сервер игнорирует параметры и возвращает полный снимок.
      // Его нельзя принять за обновление выбранного склада.
      final counts = Map<String, dynamic>.from(manifest['datasets'] as Map);
      if (manifest['mode'] != kind ||
          manifest['warehouse_id'] != warehouse ||
          !setEquals(counts.keys.toSet(), expectedDatasets)) {
        throw const ApiError(
          409,
          'Сайт пока не поддерживает отдельное обновление этого режима. Требуется обновление сайта. Локальная база сохранена.',
        );
      }
      final staged = <String, List<Map<String, dynamic>>>{};
      const labels = {
        'parts': 'Наименования и штрихкоды',
        'units': 'Единицы измерения',
        'warehouses': 'Склад',
        'operations': 'Документы склада',
        'purchases': 'Ожидают приёмки',
        'locations': 'Места хранения',
        'stock': 'Складские позиции',
        'repairs': 'Заявки на ремонт',
      };
      for (final entry in counts.entries) {
        await checkLease();
        final expected = entry.value as int;
        if (expected < 0) {
          throw const FormatException('Неверное количество позиций.');
        }
        staged[entry.key] = [];
        if (expected == 0) continue;
        int? offset = 0;
        do {
          progress =
              '${labels[entry.key]}: ${staged[entry.key]!.length}/$expected';
          notifyListeners();
          final page = await api!.json(
            'snapshot/${manifest['id']}/${entry.key}/?offset=$offset',
          );
          staged[entry.key]!.addAll(
            (page['results'] as List).map(
              (row) => Map<String, dynamic>.from(row as Map),
            ),
          );
          final next = page['next_offset'] as int?;
          if ((next != null && next <= offset!) ||
              staged[entry.key]!.length > expected) {
            throw const FormatException('Сайт вернул неверную страницу.');
          }
          offset = next;
        } while (offset != null);
        if (staged[entry.key]!.length != expected ||
            staged[entry.key]!.map((row) => row['id']).toSet().length !=
                expected) {
          throw const FormatException(
            'Данные обновления загружены не полностью.',
          );
        }
      }
      if (scope != activeScope) return false;
      await checkLease();
      await store.transaction(() async {
        final prior = await store.rows(scope, 'operations');
        await store.replaceOperationSnapshot(
          scope,
          staged,
          kind,
          warehouse,
          manifest['created_at'] as String,
        );
        await recordOperationNotices(
          store,
          scope,
          profile['user_id'],
          prior,
          staged['operations'] ?? [],
        );
      });
      notice = switch (kind) {
        'receipt' => 'Данные приёмки обновлены.',
        'issue' => 'Данные выдачи обновлены.',
        'balance' => 'Данные ввода и корректировки обновлены.',
        _ => 'Данные пересчёта обновлены.',
      };
      return true;
    } catch (e) {
      reportSyncFailure(e);
      return false;
    } finally {
      await endSynchronization(activeScope);
    }
  }

  Future<Map<String, dynamic>> enrich(int partId) async {
    final result = await api!.json('parts/$partId/enrich/', body: {});
    if (result['part'] is Map) {
      await store.put(
        scope,
        'parts',
        '$partId',
        Map<String, dynamic>.from(result['part'] as Map),
      );
    }
    await store.put(scope, 'lookup', '$partId', {
      'part_id': partId,
      'status': result['status'],
      'message': result['message'],
    });
    await reload();
    return result;
  }

  @override
  void dispose() {
    timer?.cancel();
    refreshTimer?.cancel();
    _leaseTimer?.cancel();
    api?.close();
    super.dispose();
  }
}
