import '../data/store.dart';
import 'queue_info.dart';

const journalFilters = {
  'all': 'Все',
  'correction': 'Корректировка',
  'error': 'Ошибка',
  'queued': 'На устройстве',
  'submitted': 'На подтверждении',
  'posted': 'Проведено',
  'done': 'Отправлено',
  'cancelled': 'Отменено',
};

String documentStatus(Map<String, dynamic> row) {
  final review = row['review'] as Map?;
  if (review?['status'] == 'correction') return 'correction';
  if (review?['status'] == 'submitted') return 'submitted';
  return '${row['status'] ?? 'submitted'}';
}

String documentStatusLabel(Map<String, dynamic> row) {
  if ((row['review'] as Map?)?['status'] == 'submitted') {
    return 'Корректировка на подтверждении';
  }
  return switch (documentStatus(row)) {
    'correction' => 'Требуется корректировка',
    'posted' => 'Подтверждено механиком',
    'cancelled' => 'Отменено',
    _ => 'Ожидает подтверждения механика',
  };
}

class JournalFilter {
  JournalFilter(this.info);
  final QueueInfo info;
  String normalize(Object? value) =>
      '$value'.toLowerCase().replaceAll('ё', 'е').replaceAll(',', '.');
  bool matches(String text, String query) =>
      normalize(query)
          .split(RegExp(r'\s+'))
          .where((w) => w.isNotEmpty)
          .every(normalize(text).contains);

  String documentText(Map<String, dynamic> row) {
    final values = <Object?>[
      row['id'],
      row['client_id'],
      row['comment'],
      row['occurred_at'],
      info.warehouse(row['warehouse_id']),
      documentStatusLabel(row),
      (row['review'] as Map?)?['reason'],
    ];
    final date = DateTime.tryParse('${row['occurred_at'] ?? ''}')?.toLocal();
    if (date != null) {
      values.add(
        '${date.day.toString().padLeft(2, '0')}.${date.month.toString().padLeft(2, '0')}.${date.year}',
      );
    }
    for (final line in [
      ...row['lines'] as List? ?? [],
      ...((row['review'] as Map?)?['proposal'] as Map?)?['lines'] as List? ??
          [],
    ]) {
      final part = info.part((line as Map)['part_id']);
      values.addAll([
        info.name(part),
        part?['article'],
        part?['barcode'],
        part?['barcodes'],
        line['quantity'],
        line['container'],
        line['storage_location'],
        line['comment'],
      ]);
    }
    return normalize(values.join(' '));
  }

  bool queue(OutboxData row, String status, String query) {
    final state = row.status == 'error'
        ? 'error'
        : row.status == 'done'
        ? 'done'
        : 'queued';
    if (status != 'all' && status != state) return false;
    final payload = info.payload(row);
    return matches(
      '${row.sequence} ${row.error ?? ''} ${documentText(payload)} ${payload['name'] ?? ''} ${payload['barcode'] ?? ''}',
      query,
    );
  }

  bool document(Map<String, dynamic> row, String status, String query) =>
      (status == 'all' || documentStatus(row) == status) &&
      matches(documentText(row), query);
}
