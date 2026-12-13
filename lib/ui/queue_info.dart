import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';

import '../data/controller.dart';
import '../data/store.dart';
import 'theme.dart';

/// Один индекс для всего списка: имена не требуют повторной сборки каталога.
class QueueInfo {
  QueueInfo(this.c)
    : parts = {for (final p in c.historyCatalog) '${p['id']}': p},
      commands = {for (final r in c.outbox) r.commandId: r};
  final WarehouseController c;
  final Map<String, Map<String, dynamic>> parts;
  final Map<String, OutboxData> commands;

  Map<String, dynamic> payload(OutboxData row) =>
      Map<String, dynamic>.from(jsonDecode(row.payload) as Map);

  OutboxData? dependency(Object? reference) {
    if (reference is! String || !reference.startsWith('local:')) return null;
    var id = reference.substring(6);
    final visited = <String>{};
    while (visited.add(id) && c.queueAliases.containsKey(id)) {
      id = c.queueAliases[id]!;
    }
    return commands[id];
  }

  Map<String, dynamic>? part(Object? reference) {
    final command = dependency(reference);
    if (command == null) return parts['$reference'];
    final values = payload(command);
    final result = command.result == null
        ? null
        : jsonDecode(command.result!) as Map;
    final id = result?['id'] ?? values['id'] ?? 'local:${command.commandId}';
    return parts['$id'] ?? {...values, 'id': id, '_photo': command.photoPath};
  }

  List<OutboxData> dependencies(OutboxData row) {
    if (!['operation', 'balance_review'].contains(row.action)) return [];
    final found = <String, OutboxData>{};
    for (final line in payload(row)['lines'] as List? ?? []) {
      final command = dependency((line as Map)['part_id']);
      if (command != null) found[command.commandId] = command;
    }
    return found.values.toList();
  }

  String name(Map<String, dynamic>? p) {
    final value = '${p?['name'] ?? ''}'.trim();
    if (value.isNotEmpty) return value;
    return '${p?['barcode'] ?? ''}'.isNotEmpty
        ? 'Товар ${p!['barcode']}'
        : 'Товар не найден в локальной базе';
  }

  String warehouse(Object? id) =>
      '${c.rows('warehouses').where((row) => row['id'] == id).firstOrNull?['name'] ?? 'Склад №$id'}';
  String unit(Map<String, dynamic>? p) =>
      '${c.rows('units').where((row) => row['id'] == p?['unit_id']).firstOrNull?['unit'] ?? ''}';

  Map<String, dynamic>? stock(Map<String, dynamic> operation, Map line) {
    final p = part(line['part_id']);
    return c
        .rows('stock')
        .where(
          (s) =>
              s['warehouse_id'] == operation['warehouse_id'] &&
              s['part_id'] == (p?['id'] ?? line['part_id']) &&
              s['container'] == (line['container'] ?? '') &&
              s['storage_location'] == (line['storage_location'] ?? '') &&
              s['quality'] == (line['quality'] ?? 'new'),
        )
        .firstOrNull;
  }
}

class QueueRecordInfo extends StatelessWidget {
  const QueueRecordInfo(
    this.info,
    this.row, {
    super.key,
    this.showLines = true,
  });
  final QueueInfo info;
  final OutboxData row;
  final bool showLines;

  @override
  Widget build(BuildContext context) {
    final value = info.payload(row);
    final date = row.createdAt.toLocal();
    final localizations = MaterialLocalizations.of(context);
    final result = row.result == null ? null : jsonDecode(row.result!) as Map;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Запись устройства №${row.sequence} · ${localizations.formatShortDate(date)} '
          '${localizations.formatTimeOfDay(TimeOfDay.fromDateTime(date), alwaysUse24HourFormat: true)}',
          style: const TextStyle(fontSize: 12, color: Colors.black54),
        ),
        if (result?['id'] != null)
          Text(
            'Номер на сайте: ${result!['id']}',
            style: const TextStyle(fontSize: 12, color: Colors.black54),
          ),
        if ([
          'operation',
          'balance_review',
          'location',
        ].contains(row.action)) ...[
          const SizedBox(height: 6),
          Text('Склад: ${info.warehouse(value['warehouse_id'])}'),
        ],
        if (['operation', 'balance_review'].contains(row.action) && showLines)
          for (final line in value['lines'] as List? ?? []) ...[
            const Divider(height: 20),
            QueueLineInfo(info, value, Map<String, dynamic>.from(line as Map)),
          ],
        if (row.action == 'part') ...[
          const SizedBox(height: 8),
          QueueProductInfo(
            info,
            info.part('local:${row.commandId}'),
            barcode: value['barcode'] as String?,
          ),
          Text(
            row.photoPath != null
                ? 'Фотография сохранена на устройстве'
                : 'Без фотографии',
          ),
        ],
        if (row.action == 'location')
          Text(
            'Контейнер: ${value['container'] ?? '—'} · Место: ${value['name'] ?? '—'}',
          ),
        if ('${value['comment'] ?? ''}'.trim().isNotEmpty) ...[
          const SizedBox(height: 6),
          Text('Комментарий: ${value['comment']}'),
        ],
      ],
    );
  }
}

class QueueProductInfo extends StatelessWidget {
  const QueueProductInfo(this.info, this.part, {super.key, this.barcode});
  final QueueInfo info;
  final Map<String, dynamic>? part;
  final String? barcode;

  @override
  Widget build(BuildContext context) {
    final path = part == null ? '' : info.c.photoPath(part!);
    final codes = {
      if (barcode != null && barcode!.isNotEmpty) barcode!,
      ...((part?['barcodes'] as List? ?? []).whereType<String>()),
      if ('${part?['barcode'] ?? ''}'.isNotEmpty) '${part!['barcode']}',
    };
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (path.isNotEmpty) ...[
          ClipRRect(
            borderRadius: BorderRadius.circular(10),
            child: Image.file(
              File(path),
              width: 60,
              height: 60,
              fit: BoxFit.cover,
              errorBuilder: (_, _, _) =>
                  const Icon(Icons.photo_outlined, color: teal),
            ),
          ),
          const SizedBox(width: 10),
        ],
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                info.name(part),
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
              Text(
                codes.isEmpty
                    ? 'Штрихкод не указан'
                    : 'Штрихкод: ${codes.join(', ')}',
              ),
              if ('${part?['manufacturer'] ?? ''}'.isNotEmpty)
                Text('Производитель: ${part!['manufacturer']}'),
            ],
          ),
        ),
      ],
    );
  }
}

class QueueLineInfo extends StatelessWidget {
  const QueueLineInfo(this.info, this.operation, this.line, {super.key});
  final QueueInfo info;
  final Map<String, dynamic> operation;
  final Map<String, dynamic> line;

  @override
  Widget build(BuildContext context) {
    final part = info.part(line['part_id']);
    final unit = info.unit(part);
    final stock = info.stock(operation, line);
    final recount = ['inventory', 'balance'].contains(operation['kind']);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        QueueProductInfo(info, part),
        const SizedBox(height: 6),
        Text(
          '${recount ? 'Итоговое количество' : 'Количество'}: ${line['quantity']} $unit',
        ),
        Text(
          'Контейнер: ${'${line['container'] ?? ''}'.isEmpty ? '—' : line['container']} · '
          'Место: ${'${line['storage_location'] ?? ''}'.isEmpty ? '—' : line['storage_location']}',
        ),
        Text('Качество: ${qualityLabel(line['quality'])}'),
        if (line['expected_quantity'] != null)
          Text('При создании: ${line['expected_quantity']} $unit'),
        if (stock != null)
          Text(
            'По последней базе: ${stock['physical'] ?? stock['quantity']} $unit',
          ),
        if (stock == null && recount)
          const Text(
            'Позиция пока отсутствует в загруженных остатках.',
            style: TextStyle(fontSize: 12, color: Colors.black54),
          ),
        if (line['purchase_line_id'] != null)
          Text('Позиция закупки №${line['purchase_line_id']}'),
      ],
    );
  }
}
