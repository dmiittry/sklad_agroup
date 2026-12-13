import 'dart:async';

import 'package:agroup_storekeeper/ui/swipe_refresh.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'upward overscroll refreshes once; ordinary scrolling and jumps do not',
    (tester) async {
      final scroll = ScrollController();
      final finished = Completer<void>();
      var calls = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SwipeRefresh(
              onRefresh: () {
                calls++;
                return finished.future;
              },
              child: ListView.builder(
                controller: scroll,
                physics: const AlwaysScrollableScrollPhysics(
                  parent: ClampingScrollPhysics(),
                ),
                itemCount: 50,
                itemBuilder: (_, index) =>
                    SizedBox(height: 80, child: Text('$index')),
              ),
            ),
          ),
        ),
      );
      await tester.drag(find.byType(ListView), const Offset(0, -200));
      await tester.pumpAndSettle();
      expect(calls, 0);
      scroll.jumpTo(scroll.position.maxScrollExtent);
      await tester.pumpAndSettle();
      expect(calls, 0);
      await tester.drag(find.byType(ListView), const Offset(0, -160));
      await tester.pump();
      expect(calls, 1);
      await tester.drag(find.byType(ListView), const Offset(0, -160));
      await tester.pump();
      expect(calls, 1);
      finished.complete();
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox());
      scroll.dispose();
    },
  );

  testWidgets(
    'swipe refresh works with short lists and respects disabled state',
    (tester) async {
      var calls = 0;
      Widget page(bool enabled) => MaterialApp(
        home: Scaffold(
          body: SwipeRefresh(
            enabled: enabled,
            onRefresh: () async {
              calls++;
            },
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(
                parent: ClampingScrollPhysics(),
              ),
              children: const [Text('Пустой список')],
            ),
          ),
        ),
      );
      await tester.pumpWidget(page(false));
      await tester.drag(find.byType(ListView), const Offset(0, -160));
      await tester.pumpAndSettle();
      expect(calls, 0);
      await tester.pumpWidget(page(true));
      await tester.drag(find.byType(ListView), const Offset(0, -160));
      await tester.pumpAndSettle();
      expect(calls, 1);
    },
  );
}
