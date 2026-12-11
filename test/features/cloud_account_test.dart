import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:jenderalcode_mobile/core/rpc/models.dart';
import 'package:jenderalcode_mobile/core/rpc/rpc_client.dart';
import 'package:jenderalcode_mobile/core/theme/app_theme.dart';
import 'package:jenderalcode_mobile/features/cloud/cloud_account.dart';
import 'package:jenderalcode_mobile/features/cloud/cloud_widgets.dart';

Json signedIn() => {
      'signed_in': true,
      'account': {
        'user': {'id': 7, 'email': 'a@b.c', 'name': 'Ana', 'billing': 'prepaid'},
        'requests_left': 1287,
        'expires_at': '2027-01-14T09:05:00Z',
        'passes': [
          {
            'id': 1, 'plan_code': 'free-daily', 'plan_name': 'Free daily', 'requests_total': 100,
            'requests_used': 13, 'models': ['irham-model-flash'], 'starts_at': '2026-12-11T00:00:00Z',
            'expires_at': '2026-12-12T00:00:00Z', 'exhausted': false,
          },
          {
            'id': 2, 'plan_code': 'pro-30', 'plan_name': 'Pro 30 days', 'requests_total': 1500,
            'requests_used': 300, 'models': ['irham-model-flash', 7], 'starts_at': '2026-12-15T00:00:00Z',
            'expires_at': '2027-01-14T09:05:00Z', 'exhausted': false,
          },
        ],
      },
      'error': null,
    };

RpcClient fakeRpc(Future<Json> Function(String method) answer) {
  late RpcClient c;
  c = RpcClient(
    newId: () => 'r1',
    transport: (m) async {
      final method = m['method'] as String;
      try {
        final r = await answer(method);
        c.handleMessage({'t': 'res', 'id': 'r1', 'ok': true, 'result': r});
      } on RpcError catch (e) {
        c.handleMessage({
          't': 'res', 'id': 'r1', 'ok': false,
          'error': {'code': e.code, 'message': e.message},
        });
      }
      return 'env1';
    },
  );
  return c;
}

void main() {
  group('parsing', () {
    test('a signed-in account with passes', () {
      final i = CloudAccountInfo.fromJson(signedIn());
      expect(i.supported, isTrue);
      expect(i.signedIn, isTrue);
      expect(i.error, isNull);
      final a = i.account!;
      expect(a.userId, 7);
      expect(a.email, 'a@b.c');
      expect(a.name, 'Ana');
      expect(a.billing, 'prepaid');
      expect(a.requestsLeft, 1287);
      expect(a.expiresAt, DateTime.utc(2027, 1, 14, 9, 5));
      expect(a.passes, hasLength(2));
      final free = a.passes[0];
      expect(free.isFreeDaily, isTrue);
      expect(free.requestsLeft, 87);
      expect(free.leftFraction, closeTo(0.87, 1e-9));
      final pro = a.passes[1];
      expect(pro.isFreeDaily, isFalse);
      expect(pro.models, ['irham-model-flash']);
      expect(pro.startsAt, DateTime.utc(2026, 12, 15));
      expect(pro.requestsLeft, 1200);
    });

    test('not signed in: account null, no error', () {
      final i = CloudAccountInfo.fromJson({'signed_in': false, 'account': null, 'error': null});
      expect(i.signedIn, isFalse);
      expect(i.account, isNull);
      expect(i.error, isNull);
      expect(cloudChipText(i), 'JenderalCode Cloud: not signed in');
    });

    test('signed in but the Cloud is unreachable: error, no account', () {
      final i = CloudAccountInfo.fromJson(
          {'signed_in': true, 'account': null, 'error': 'error sending request'});
      expect(i.signedIn, isTrue);
      expect(i.account, isNull);
      expect(i.error, 'error sending request');
      expect(cloudChipText(i), 'JenderalCode Cloud: error sending request');
    });

    test('missing and wrongly typed fields fall back', () {
      final i = CloudAccountInfo.fromJson({
        'account': {'user': 'x', 'requests_left': '5', 'expires_at': 'nope', 'passes': 'x'},
        'error': '  ',
      });
      expect(i.signedIn, isFalse);
      expect(i.error, isNull);
      final a = i.account!;
      expect(a.email, '');
      expect(a.billing, 'prepaid');
      expect(a.requestsLeft, 0);
      expect(a.expiresAt, isNull);
      expect(a.passes, isEmpty);
      final p = CloudPass.fromJson({'requests_total': 10, 'requests_used': 15, 'exhausted': true});
      expect(p.requestsLeft, 0);
      expect(p.leftFraction, 0);
      expect(p.exhausted, isTrue);
      expect(CloudPass.fromJson({}).leftFraction, 0);
    });
  });

  group('fetchCloudAccount', () {
    test('parses the answer', () async {
      final i = await fetchCloudAccount(fakeRpc((m) async {
        expect(m, 'cloud.account');
        return signedIn();
      }));
      expect(i.account?.requestsLeft, 1287);
    });

    test('an older desktop is unsupported, not an error', () async {
      final i = await fetchCloudAccount(
          fakeRpc((_) async => throw const RpcError('bad_request', 'unknown method cloud.account')));
      expect(i.supported, isFalse);
      expect(cloudChipText(i), isNull);
    });

    test('other errors are rethrown', () async {
      expect(
        fetchCloudAccount(fakeRpc((_) async => throw const RpcError('remote_disabled'))),
        throwsA(isA<RpcError>().having((e) => e.code, 'code', 'remote_disabled')),
      );
    });
  });

  group('labels', () {
    final now = DateTime.utc(2026, 12, 11, 12);
    test('free pass resets at midnight', () {
      final p = CloudAccountInfo.fromJson(signedIn()).account!.passes[0];
      expect(passTitle(p), 'Free today');
      expect(passExpiryLabel(p, now: now), 'Free today · resets at midnight');
    });

    test('paid pass shows its expiry and time left', () {
      final p = CloudPass.fromJson({
        'plan_code': 'pro', 'plan_name': 'Pro', 'expires_at': '2026-12-14T15:30:00Z',
      });
      expect(passTitle(p), 'Pro');
      expect(passExpiryLabel(p, now: now),
          'Expires ${formatCloudDate(p.expiresAt!)} · in 3d 3h');
      expect(passExpiryLabel(p, now: DateTime.utc(2027)), startsWith('Expired '));
      expect(passExpiryLabel(CloudPass.fromJson({'plan_code': 'x'})), 'No expiry date');
      expect(passTitle(CloudPass.fromJson({'plan_code': 'x'})), 'x');
    });

    test('chip text and number grouping', () {
      expect(cloudChipText(CloudAccountInfo.fromJson(signedIn())), 'a@b.c · 1,287 requests left');
      final one = signedIn();
      (one['account'] as Json)['requests_left'] = 1;
      expect(cloudChipText(CloudAccountInfo.fromJson(one)), 'a@b.c · 1 request left');
      expect(groupThousands(0), '0');
      expect(groupThousands(999), '999');
      expect(groupThousands(1000000), '1,000,000');
    });

    test('time left', () {
      expect(timeLeft(now.add(const Duration(minutes: 125)), now), 'in 2h 5m');
      expect(timeLeft(now.add(const Duration(minutes: 7)), now), 'in 7m');
      expect(timeLeft(now.add(const Duration(seconds: 7)), now), 'in <1m');
      expect(timeLeft(now.subtract(const Duration(seconds: 1)), now), isNull);
    });
  });

  group('card', () {
    Future<void> pump(WidgetTester t, CloudAccountInfo info) => t.pumpWidget(ProviderScope(
          overrides: [cloudAccountProvider('d').overrideWith((_) async => info)],
          child: MaterialApp(
            theme: buildTheme(Brightness.light),
            home: const Scaffold(
              body: SingleChildScrollView(
                child: Column(children: [CloudAccountCard(desktopId: 'd'), CloudChatLine(desktopId: 'd')]),
              ),
            ),
          ),
        ));

    testWidgets('signed in: email, balance and passes', (t) async {
      await pump(t, CloudAccountInfo.fromJson(signedIn()));
      await t.pumpAndSettle();
      expect(find.text('JenderalCode Cloud'), findsOneWidget);
      expect(find.text('a@b.c'), findsOneWidget);
      expect(find.text('1,287'), findsOneWidget);
      expect(find.text('Free today · resets at midnight'), findsOneWidget);
      expect(find.text('Pro 30 days'), findsOneWidget);
      expect(find.text('1,200 / 1,500'), findsOneWidget);
      expect(find.text('a@b.c · 1,287 requests left'), findsOneWidget);
    });

    testWidgets('not signed in shows the hint', (t) async {
      await pump(t, const CloudAccountInfo(signedIn: false));
      await t.pumpAndSettle();
      expect(find.text(cloudSignInHint), findsOneWidget);
    });

    testWidgets('an older desktop asks for an update and hides the chat line', (t) async {
      await pump(t, CloudAccountInfo.unsupported);
      await t.pumpAndSettle();
      expect(find.text(cloudUpdateHint), findsOneWidget);
      expect(find.byIcon(Icons.cloud_outlined), findsOneWidget, reason: 'only the card header');
    });
  });

  group('5-hour windows', () {
    final now = DateTime.utc(2026, 12, 12, 10);
    test('free window pass: running window shows its reset time', () {
      final p = CloudPass.fromJson({
        'id': 1, 'plan_code': 'free', 'plan_name': 'Gratis', 'requests_total': 100,
        'requests_used': 100, 'expires_at': '2026-12-12T12:00:00Z', 'exhausted': false,
        'window_hours': 5, 'window_resets_at': '2026-12-12T12:00:00Z', 'free': true,
      });
      expect(p.isFree, isTrue);
      expect(p.isFreeDaily, isFalse);
      expect(p.windowHours, 5);
      expect(p.requestsLeft, 0);
      expect(passTitle(p), 'Free');
      final label = passExpiryLabel(p, now: now);
      expect(label, startsWith('Per 5 h · resets '));
      expect(label, contains('(in 2h 0m)'));
      expect(label, isNot(contains('until')));
    });
    test('free window pass without a running window', () {
      final p = CloudPass.fromJson({
        'id': 1, 'plan_code': 'free', 'requests_total': 400, 'requests_used': 0,
        'window_hours': 5, 'window_resets_at': null, 'free': true,
      });
      expect(passExpiryLabel(p, now: now), 'Per 5 h · starts with your next request');
    });
    test('paid monthly pass shows the window and its end date', () {
      final p = CloudPass.fromJson({
        'id': 2, 'plan_code': 'monthly-400', 'plan_name': 'Bulanan', 'requests_total': 400,
        'requests_used': 12, 'expires_at': '2027-01-11T10:00:00Z', 'window_hours': 5,
        'window_resets_at': '2026-12-12T13:00:00Z', 'free': false,
      });
      expect(p.isFree, isFalse);
      expect(passTitle(p), 'Bulanan');
      expect(passExpiryLabel(p, now: now), contains('· until '));
    });
    test('old servers: no window fields', () {
      final p = CloudPass.fromJson({'id': 3, 'plan_code': 'daily-400', 'requests_total': 400, 'requests_used': 1});
      expect(p.windowHours, 0);
      expect(p.windowResetsAt, isNull);
      expect(p.isFree, isFalse);
    });
  });
}
