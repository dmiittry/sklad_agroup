import 'dart:convert';
import 'dart:io';

import 'package:agroup_storekeeper/data/app_update.dart';
import 'package:agroup_storekeeper/ui/app_update_ui.dart';
import 'package:crypto/crypto.dart' show sha256;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

final feed = Uri.parse(
  'https://agroup14.ru/downloads/android/agroup-kladovshik.json',
);
final apkBytes = utf8.encode('fake apk bytes ' * 1000);

Map<String, Object?> feedJson({
  Object? url,
  Object? sha,
  Object? size,
  int build = 3009,
  int minBuild = 0,
}) => {
  'version': '0.6.0',
  'build': build,
  'url': url ?? 'agroup-kladovshik-0.6.0.apk',
  'sha256': sha ?? sha256.convert(apkBytes).toString(),
  'size': size ?? apkBytes.length,
  'notes': 'Обновление с сайта.',
  'min_build': minBuild,
};

const installed = InstalledApp(
  build: 3008,
  version: '0.5.0',
  selfUpdate: true,
  canInstall: false,
);

void main() {
  group('описание версии', () {
    test('разбирается, ссылка — относительно описания', () {
      final r = AppRelease.parse(feedJson(), feed);
      expect(r.build, 3009);
      expect(
        r.url.toString(),
        'https://agroup14.ru/downloads/android/agroup-kladovshik-0.6.0.apk',
      );
      expect(r.isNewerThan(3008), isTrue);
      expect(r.isNewerThan(3009), isFalse);
      expect(r.isRequiredFor(3008), isFalse);
      expect(
        AppRelease.parse(feedJson(minBuild: 3009), feed).isRequiredFor(3008),
        isTrue,
      );
    });

    test('файл только по https и только с нашего сервера', () {
      expect(
        () => AppRelease.parse(feedJson(url: 'http://agroup14.ru/a.apk'), feed),
        throwsFormatException,
      );
      expect(
        () =>
            AppRelease.parse(feedJson(url: 'https://evil.example/a.apk'), feed),
        throwsFormatException,
      );
      expect(
        () => AppRelease.parse(feedJson(sha: 'abc'), feed),
        throwsFormatException,
      );
      expect(
        () => AppRelease.parse(feedJson(size: 0), feed),
        throwsFormatException,
      );
      expect(() => AppRelease.parse(['x'], feed), throwsFormatException);
    });
  });

  group('проверка и скачивание', () {
    late Directory tmp;
    setUp(
      () => tmp = Directory.systemTemp.createTempSync('storekeeper_update_'),
    );
    tearDown(() => tmp.deleteSync(recursive: true));

    AppUpdater updater(Map<String, Object?> json, {List<int>? body}) =>
        AppUpdater(
          feedUrl: feed.toString(),
          workDir: () async => tmp,
          client: MockClient.streaming((request, _) async {
            if (request.url.path.endsWith('.json')) {
              return http.StreamedResponse(
                Stream.value(utf8.encode(jsonEncode(json))),
                200,
              );
            }
            final bytes = body ?? apkBytes;
            return http.StreamedResponse(
              Stream.fromIterable([bytes.sublist(0, 100), bytes.sublist(100)]),
              200,
            );
          }),
        );

    test('предлагает только более новую сборку и только APK с сайта', () async {
      expect(await updater(feedJson()).check(installed), isNotNull);
      expect(await updater(feedJson(build: 3008)).check(installed), isNull);
      const store = InstalledApp(
        build: 1,
        version: '1.0.0',
        selfUpdate: false,
        canInstall: false,
      );
      expect(await updater(feedJson()).check(store), isNull);
    });

    test('сервер недоступен — понятная ошибка', () async {
      final u = AppUpdater(
        feedUrl: feed.toString(),
        client: MockClient((_) async => http.Response('not found', 404)),
      );
      expect(u.latest(), throwsA(isA<UpdateException>()));
    });

    test('скачанный файл проверяется по контрольной сумме', () async {
      final u = updater(feedJson());
      final release = await u.latest();
      final seen = <int>[];
      final file = await u.download(
        release,
        onProgress: (got, _) => seen.add(got),
      );
      expect(file.readAsBytesSync(), apkBytes);
      expect(seen.last, apkBytes.length);
    });

    test('испорченный файл отклоняется и не остаётся на телефоне', () async {
      final broken = List<int>.from(apkBytes)..[5] = 0;
      final u = updater(feedJson(), body: broken);
      final release = await u.latest();
      await expectLater(u.download(release), throwsA(isA<UpdateException>()));
      final left = Directory('${tmp.path}/app_update').listSync();
      expect(left, isEmpty);
    });

    test('недокачанный файл отклоняется', () async {
      final u = updater(feedJson(), body: apkBytes.sublist(0, 500));
      await expectLater(
        u.download(await u.latest()),
        throwsA(isA<UpdateException>()),
      );
    });
  });

  testWidgets('окно обновления: «Позже» есть, у обязательного — нет', (
    tester,
  ) async {
    Future<void> show(UpdateOffer offer) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: UpdateOfferDialog(offer: offer)),
        ),
      );
    }

    await show(UpdateOffer(installed, AppRelease.parse(feedJson(), feed)));
    expect(find.text('Доступна версия 0.6.0'), findsOneWidget);
    expect(find.text('Позже'), findsOneWidget);
    expect(find.text('Обновление с сайта.'), findsOneWidget);

    await show(
      UpdateOffer(installed, AppRelease.parse(feedJson(minBuild: 3009), feed)),
    );
    expect(find.text('Позже'), findsNothing);
    expect(find.textContaining('обязательно'), findsOneWidget);
  });
}
