import 'dart:convert';

import 'package:agroup_storekeeper/data/store.dart';
import 'package:agroup_storekeeper/main.dart';
import 'package:agroup_storekeeper/ui/part.dart';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'entry_test.dart' show prepare, position;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'article of existing part queues a versioned patch before balance',
    () async {
      final store = Store(NativeDatabase.memory());
      final c = await prepare(store);
      await c.saveEntry(
        {
          'barcode': '0123',
          'version': 'v1',
          'article': ' A-42 ',
          'name': 'Не менять',
        },
        position(),
        boundPartId: 8,
      );
      final queue = await store.queue(c.scope);
      expect(queue.map((r) => r.action), ['part', 'operation']);
      expect(jsonDecode(queue.first.payload), {
        'id': 8,
        'version': 'v1',
        'barcode': '0123',
        'article': 'A-42',
      });
      expect(
        (jsonDecode(queue.last.payload) as Map)['lines'][0]['part_id'],
        'local:${queue.first.commandId}',
      );
      c.dispose();
      await store.close();
    },
  );

  test('new article survives offline queue reload', () async {
    final store = Store(NativeDatabase.memory());
    final c = await prepare(store);
    await c.saveEntry({
      'name': 'Новая',
      'article': 'N-24',
      'barcode': '',
    }, position());
    await c.reload();
    expect(
      c.catalog.firstWhere((p) => p['name'] == 'Новая')['article'],
      'N-24',
    );
    c.dispose();
    await store.close();
  });

  testWidgets(
    'discard confirms and clears only current draft without validation',
    (tester) async {
      final store = Store(NativeDatabase.memory());
      final c = (await tester.runAsync(() => prepare(store)))!;
      await tester.runAsync(() async {
        await store.put(c.scope, 'drafts', 'issue', {'keep': true});
        await store.enqueue(c.scope, 'keep-command', 'part', {
          'name': 'Сохранённая',
        });
      });
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute<void>(
                    builder: (_) => PartPage(c, stockEntry: true),
                  ),
                ),
                child: const Text('Открыть ввод'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Открыть ввод'));
      await tester.pump();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pumpAndSettle();
      final article = find.widgetWithText(TextFormField, 'Артикул');
      await tester.scrollUntilVisible(
        article,
        160,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.enterText(article, 'DRAFT-42');
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      expect(
        (await tester.runAsync(
          () => store.row(c.scope, 'drafts', 'entry'),
        ))?['article'],
        'DRAFT-42',
      );
      final exit = find.text('Выйти без сохранения');
      await tester.scrollUntilVisible(
        exit,
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(exit);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Остаться'));
      await tester.pumpAndSettle();
      expect(find.byType(PartPage), findsOneWidget);
      await tester.tap(exit);
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(of: find.byType(AlertDialog), matching: exit),
      );
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 100)),
      );
      await tester.pumpAndSettle();
      expect(find.byType(PartPage), findsNothing);
      expect(
        await tester.runAsync(() => store.row(c.scope, 'drafts', 'entry')),
        isNull,
      );
      expect(
        await tester.runAsync(() => store.row(c.scope, 'drafts', 'issue')),
        {'keep': true},
      );
      expect((await tester.runAsync(() => store.queue(c.scope)))!.length, 1);
      await tester.pumpWidget(const SizedBox());
      c.dispose();
      await store.close();
    },
  );

  testWidgets('connection banner scrolls out with page on compact phone', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final store = Store(NativeDatabase.memory());
    final c = (await tester.runAsync(() => prepare(store)))!;
    await tester.pumpWidget(WarehouseApp(c));
    await tester.pumpAndSettle();
    final status = find.byKey(const ValueKey('connection-status'));
    final before = tester.getTopLeft(status).dy;
    await tester.drag(find.byType(ListView).first, const Offset(0, -420));
    await tester.pumpAndSettle();
    if (status.evaluate().isNotEmpty) {
      expect(tester.getTopLeft(status).dy, lessThan(before - 30));
    }
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    c.dispose();
    await store.close();
  });
}
