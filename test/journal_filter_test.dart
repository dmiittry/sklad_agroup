import 'package:agroup_storekeeper/data/controller.dart';
import 'package:agroup_storekeeper/data/store.dart';
import 'package:agroup_storekeeper/ui/journal_filter.dart';
import 'package:agroup_storekeeper/ui/queue_info.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'journal combines status and words from stock, catalog and error',
    () async {
      final store = Store(NativeDatabase.memory());
      final c = WarehouseController(store)..scope = 'journal-test';
      c.data = {
        'parts': [
          {
            'id': 1,
            'name': 'Тормоз',
            'article': 'ART-12',
            'barcodes': ['4600123'],
          },
        ],
        'warehouses': [
          {'id': 2, 'name': 'Основной склад'},
        ],
      };
      await store.enqueue(c.scope, 'q1', 'operation', {
        'kind': 'balance',
        'warehouse_id': 2,
        'lines': [
          {
            'part_id': 1,
            'quantity': '3',
            'container': 'К-4',
            'storage_location': 'А-5',
          },
        ],
      });
      final row = (await store.queue(c.scope)).single;
      await store.mark(
        row.sequence,
        'error',
        error: 'Документ изменён на сайте',
      );
      final error = (await store.queue(c.scope)).single;
      final filter = JournalFilter(QueueInfo(c));
      expect(filter.queue(error, 'error', 'тормоз ART-12'), isTrue);
      expect(filter.queue(error, 'error', 'изменен'), isTrue);
      expect(filter.queue(error, 'queued', ''), isFalse);
      final doc = <String, dynamic>{
        'id': 582,
        'status': 'posted',
        'warehouse_id': 2,
        'occurred_at': '2026-10-20T09:22:00+09:00',
        'review': {'status': 'correction', 'reason': 'Пересчитайте количество'},
        'lines': [
          {'part_id': 1, 'quantity': '3', 'container': 'К-4'},
        ],
      };
      expect(filter.document(doc, 'correction', '582 тормоз'), isTrue);
      expect(filter.document(doc, 'posted', ''), isFalse);
      expect(filter.document(doc, 'correction', '4600123 к-4'), isTrue);
      expect(filter.document(doc, 'correction', 'неизвестный'), isFalse);
      expect(
        documentStatusLabel({
          ...doc,
          'review': {'status': 'submitted'},
        }),
        'Корректировка на подтверждении',
      );
      expect(
        documentStatusLabel({...doc, 'status': 'cancelled', 'review': null}),
        'Отменено',
      );
      c.dispose();
      await store.close();
    },
  );
}
