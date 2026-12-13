import 'package:agroup_storekeeper/data/operation_notices.dart';
import 'package:agroup_storekeeper/data/store.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'status notifications are scoped to owner, durable and deduplicated',
    () async {
      final store = Store(NativeDatabase.memory());
      final posted = <String, dynamic>{
        'id': 4,
        'kind': 'balance',
        'status': 'posted',
        'created_by': 1,
        'version': 1,
      };
      final correction = {
        ...posted,
        'version': 2,
        'review': {
          'status': 'correction',
          'reason': 'Проверить место',
          'requested_at': '2026-10-20T10:00:00Z',
        },
      };
      await store.transaction(
        () => recordOperationNotices(store, 'owner', 1, [], [posted]),
      );
      expect(await store.rows('owner', 'notifications'), isEmpty);
      await store.transaction(
        () => recordOperationNotices(
          store,
          'owner',
          1,
          [posted],
          [
            correction,
            {...correction, 'id': 5, 'created_by': 2},
          ],
        ),
      );
      final event = (await store.rows('owner', 'notifications')).single;
      expect(event['message'], contains('Проверить место'));
      expect(event['delivered'], isFalse);
      await store.transaction(
        () => recordOperationNotices(store, 'owner', 1, [posted], [correction]),
      );
      expect((await store.rows('owner', 'notifications')).length, 1);
      await store.transaction(
        () => recordOperationNotices(store, 'other', 2, [posted], [correction]),
      );
      expect(await store.rows('other', 'notifications'), isEmpty);
      await store.transaction(
        () => recordOperationNotices(
          store,
          'owner',
          1,
          [correction],
          [
            {...posted, 'version': 4},
          ],
        ),
      );
      expect((await store.rows('owner', 'notifications')).length, 2);
      await store.close();
    },
  );
}
