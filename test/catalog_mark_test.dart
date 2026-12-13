import 'package:agroup_storekeeper/data/store.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';

import 'entry_test.dart' show prepare;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'marked parts hidden after sync but history and queue retained',
    () async {
      final store = Store(NativeDatabase.memory());
      final c = await prepare(store);
      await store.enqueue(c.scope, 'pending-edit', 'part', {
        'id': 8,
        'name': 'Pending edit',
        'version': 'v1',
      });
      final part = Map<String, dynamic>.from(c.rows('parts').single);
      await store.put(c.scope, 'parts', '8', {...part, 'deletion_mark': true});
      await c.reload();
      expect(c.catalog, isEmpty);
      expect(c.rows('parts').single['name'], part['name']);
      expect((await store.queue(c.scope)).length, 1);
      await store.put(c.scope, 'parts', '8', {...part, 'deletion_mark': false});
      await c.reload();
      expect(c.catalog.single['id'], 8);
      c.dispose();
      await store.close();
    },
  );
}
