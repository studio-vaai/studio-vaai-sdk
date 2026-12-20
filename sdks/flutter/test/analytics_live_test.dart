// Sends analytics to the real collector, only when a shop's public client key
// is given:
//
//   flutter test test/analytics_live_test.dart \
//     --dart-define=STUDIO_VAAI_CLIENT_API_KEY=sv_client_... \
//     [--dart-define=STUDIO_VAAI_ANALYTICS_BASE_URL=https://a.studio-vaai.com]
//
// It prints only the event names and the collector's status codes.
import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:studio_vaai/analytics.dart';
import 'package:studio_vaai/studio_vaai.dart';

const _key = String.fromEnvironment('STUDIO_VAAI_CLIENT_API_KEY');
const _baseUrl = String.fromEnvironment(
  'STUDIO_VAAI_ANALYTICS_BASE_URL',
  defaultValue: defaultAnalyticsBaseUrl,
);

final class _Recording implements HttpTransport {
  final _io = IoHttpTransport();
  final statuses = <int>[];

  @override
  Future<HttpResponse> send(HttpRequest request) async {
    final response = await _io.send(request);
    statuses.add(response.status);
    return response;
  }
}

/// An experience as analytics sees it: its facts.
final class _Source implements AnalyticsSource {
  final _facts = StreamController<ExperienceEvent>.broadcast(sync: true);

  @override
  Stream<ExperienceEvent> get events => _facts.stream;

  void emit(ExperienceFact fact) =>
      _facts.add(ExperienceEvent(productId: _product, step: JourneyStep.intro, fact: fact));
}

/// A product ID is a UUID, as the core's.
const _product = '00000000-0000-4000-8000-0000000f1a77';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('the collector accepts the Flutter SDK\'s events', skip: _key.isEmpty, () async {
    // flutter_test answers every HttpClient request with 400; use real HTTP.
    final mocked = HttpOverrides.current;
    HttpOverrides.global = null;
    addTearDown(() => HttpOverrides.global = mocked);
    final transport = _Recording();
    final analytics = createTryOnAnalytics(
      clientApiKey: _key,
      baseUrl: _baseUrl,
      enabled: () => true,
      transport: transport,
    );
    final source = _Source();
    analytics.observe(source);
    analytics.entrypointImpression(_product, 'flutter-live-check');
    source.emit(
      JourneyExperienceFact(
        OpenedJourneyEvent(JourneyEntry(entry: 'flutter-live-check', subentry: null)),
      ),
    );
    source.emit(ConsentGrantedExperienceFact());
    source.emit(
      JourneyExperienceFact(ClosedJourneyEvent(step: JourneyStep.intro, presented: null)),
    );
    analytics.experimentAssigned(true);
    for (var i = 0; i < 100 && transport.statuses.length < 3; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    analytics.dispose();
    // ignore: avoid_print
    print('collector statuses: ${transport.statuses}');
    // The entry point alone, the visit, the experiment alone.
    expect(transport.statuses, hasLength(3));
    expect(transport.statuses.every((s) => s >= 200 && s < 300), isTrue);
  });
}
