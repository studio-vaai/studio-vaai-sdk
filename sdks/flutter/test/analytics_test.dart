// studio vaai analytics in the ready-made widgets: the experience's events,
// through the real core and flow, reach the collector as the web sends them.
import 'dart:convert';
import 'dart:io' show File;
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:studio_vaai/analytics.dart';
import 'package:studio_vaai/studio_vaai.dart';
import 'package:studio_vaai/testing.dart';

import 'support/harness.dart';
import 'support/scenarios.dart';

final class _Collector implements HttpTransport {
  final bodies = <Map<String, Object?>>[];

  /// The visit's last message: all its events so far.
  List<Map<String, Object?>> get visit => [
    for (final event in (bodies.lastWhere((b) => b['id'] != null)['events']! as List))
      (event as Map).cast<String, Object?>(),
  ];
  List<String> get names => [for (final e in visit) e['name']! as String];

  @override
  Future<HttpResponse> send(HttpRequest request) async {
    bodies.add(jsonDecode(utf8.decode(request.body!)) as Map<String, Object?>);
    return HttpResponse(status: 204, headers: [], body: Uint8List(0));
  }
}

void main() {
  setUpAll(loadFonts);
  late Harness h;
  late _Collector collector;
  var enabled = true;
  setUp(() {
    h = Harness();
    collector = _Collector();
    enabled = true;
    h.analytics = createTryOnAnalytics(
      clientApiKey: 'public-key',
      enabled: () => enabled,
      transport: collector,
    );
  });
  tearDown(() => h.dispose());

  Future<void> close(WidgetTester tester) async {
    h.controller.close();
    await tester.pump(const Duration(seconds: 1));
    expect(h.errors, isEmpty);
  }

  Future<void> deliver(WidgetTester tester) =>
      tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));

  testWidgets('the journey reaches the collector as one visit, as the web sends it', (
    tester,
  ) async {
    await start(tester, h);
    await scenarios['result']!(tester, h);
    await deliver(tester);
    // Nothing is sent while the try-on is open and the app in the foreground.
    expect(collector.bodies.where((b) => b['id'] != null), isEmpty);
    await close(tester);
    await deliver(tester);
    expect(
      collector.names,
      containsAllInOrder([
        'view-opened',
        'intro-shown',
        // One commit: the source opens as the consent is granted.
        'photo-source-opened',
        'consent-granted',
        'photo-accepted',
        'height-step-shown',
        // The selection opens as the height is confirmed; the height is set
        // once the API saved it.
        'variant-selection-shown',
        'height-set',
        'sizes-evaluated',
        'try-on-started',
        'try-on-result-shown',
        'view-closed',
      ]),
    );
    final message = collector.bodies.lastWhere((b) => b['id'] != null);
    expect(message.keys, unorderedEquals(['id', 'age', 'events']));
    // Every event has its own random ID.
    expect({for (final event in collector.visit) event['id']}, hasLength(collector.visit.length));
    expect(collector.visit.first['at'], 0);
    final productId = (collector.visit.first['data']! as Map)['product-id'];
    expect(productId, isNotEmpty);
    expect(collector.visit.firstWhere((e) => e['name'] == 'sizes-evaluated')['data'], {
      'product-id': productId,
      'recommended-size': 'M',
      'refused-sizes': <String>[],
    });
  });

  testWidgets('the visit is sent when the app goes to the background', (tester) async {
    await start(tester, h);
    await scenarios['height']!(tester, h);
    // As the engine reports it, one state at a time.
    void lifecycle(List<AppLifecycleState> states) {
      for (final state in states) {
        // ignore: invalid_use_of_protected_member
        tester.binding.handleAppLifecycleStateChanged(state);
      }
    }

    lifecycle([AppLifecycleState.inactive, AppLifecycleState.hidden]);
    await deliver(tester);
    expect(collector.names, containsAllInOrder(['view-opened', 'consent-granted']));
    expect(collector.names, isNot(contains('view-closed')));
    lifecycle([AppLifecycleState.inactive, AppLifecycleState.resumed]);
    await close(tester);
  });

  testWidgets('the final events of a page that goes away are still sent', (tester) async {
    await start(tester, h);
    await scenarios['height']!(tester, h);
    await deliver(tester);
    // The app leaves the page: the try-on ends with it.
    await tester.pumpWidget(const SizedBox());
    h.analytics!.dispose();
    await deliver(tester);
    expect(collector.visit.last, {
      'id': isA<String>(),
      'name': 'view-closed',
      'at': isA<int>(),
      'data': {'step': 'height'},
    });
    // Nothing after that.
    final count = collector.bodies.length;
    h.analytics!.experimentAssigned(true);
    await deliver(tester);
    expect(collector.bodies, hasLength(count));
  });

  testWidgets('a slow try-on is not reported', (tester) async {
    await start(tester, h);
    await scenarios['generating']!(tester, h);
    await tester.pump(const Duration(seconds: 31));
    await close(tester);
    await deliver(tester);
    expect(collector.names, contains('try-on-started'));
    expect(collector.names, isNot(contains('try-on-failed')));
    // The try-on's job goes on while the visit is delivered: let its last
    // request answer.
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('a size the fit gate refuses is a refused try-on, not a failed one', (tester) async {
    // No recommendation to rule M out first: the API refuses the try-on itself.
    h.api.fitGate['M'] = 'too_small';
    h.api.overrides['GET /products/${ScriptedApi.productId}/recommended-size'] = (_) =>
        ScriptedApi.problem(400, 'size-recommendation-unavailable');
    await start(tester, h);
    await scenarios['selection']!(tester, h);
    await tapPrimary(tester);
    await settleFor(tester, text('Try on L'));
    await close(tester);
    await deliver(tester);
    expect(collector.visit.firstWhere((e) => e['name'] == 'try-on-refused')['data'], {
      'variant-id': ScriptedApi.variantM,
      'size': 'M',
      'reason': 'fit-gate',
    });
    expect(collector.names, isNot(contains('try-on-failed')));
  });

  testWidgets('the size evaluation names the size the fit gate refuses', (tester) async {
    await start(tester, h);
    await scenarios['selection-gated']!(tester, h);
    await close(tester);
    await deliver(tester);
    expect(collector.visit.firstWhere((e) => e['name'] == 'sizes-evaluated')['data'], {
      'product-id': (collector.visit.first['data']! as Map)['product-id'],
      'recommended-size': 'L',
      'refused-sizes': ['M'],
    });
  });

  testWidgets('nothing is sent while the shop has analytics off', (tester) async {
    enabled = false;
    await start(tester, h);
    await scenarios['height']!(tester, h);
    await close(tester);
    await deliver(tester);
    expect(collector.bodies, isEmpty);
  });

  test('the SDK version names this package and its pubspec version', () {
    final pubspec = File('pubspec.yaml').readAsStringSync();
    final version = RegExp(r'^version: (\S+)$', multiLine: true).firstMatch(pubspec)!.group(1);
    expect(studioVaaiSdkVersion, 'studio_vaai@$version');
  });
}
