import 'store.dart';

String operationState(Map<String, dynamic> row) {
  final review = row['review'] as Map?;
  final state = review?['status'];
  return state == 'correction' || state == 'submitted'
      ? state == 'submitted'
            ? 'review_submitted'
            : 'correction'
      : '${row['status']}';
}

/// Выполняется в одной транзакции со сменой снимка и под общей арендой синхронизации.
Future<void> recordOperationNotices(
  Store store,
  String scope,
  Object? userId,
  List<Map<String, dynamic>> oldRows,
  List<Map<String, dynamic>> newRows,
) async {
  if (userId == null) return;
  final old = {for (final row in oldRows) row['id']: row};
  for (final row in newRows) {
    if (row['created_by'] != userId) continue;
    final previous = old[row['id']];
    final state = operationState(row);
    final review = row['review'] as Map?;
    final changed =
        previous != null &&
        (operationState(previous) != state ||
            state == 'correction' &&
                (previous['review'] as Map?)?['requested_at'] !=
                    review?['requested_at']);
    // Первый снимок не рассылает уведомления обо всех старых проведениях.
    if (!changed && !(previous == null && state == 'correction')) continue;
    final key = '${row['id']}:${row['version']}:$state';
    if (await store.row(scope, 'notifications', key) != null) continue;
    final status = switch (state) {
      'correction' => 'Требуется корректировка',
      'review_submitted' => 'Корректировка отправлена на подтверждение',
      'submitted' => 'Ожидает подтверждения',
      'posted' => 'Документ проведён',
      'cancelled' => 'Документ отменён',
      _ => 'Статус изменён',
    };
    final reason = '${review?['reason'] ?? ''}'.trim();
    await store.put(scope, 'notifications', key, {
      'id': key,
      'operation_id': row['id'],
      'version': row['version'],
      'title':
          '${row['kind'] == 'balance' ? 'Ввод' : 'Документ'} №${row['id']}',
      'message':
          '$status${state == 'correction' && reason.isNotEmpty ? '. $reason' : ''}',
      'state': state,
      'created_at': DateTime.now().toUtc().toIso8601String(),
      'delivered': false,
      'read': false,
    });
  }
}
