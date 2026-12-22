import 'dart:async';
import 'dart:math';

import 'package:flutter/widgets.dart'
    show AppLifecycleState, WidgetsBindingObserver, WidgetsFlutterBinding;

import '../generated/api.dart';
import '../generated/state_machine.dart' show ExperienceEvent;
import '../generated/studio_vaai_core.dart' as core;
import '../transport.dart';

/// The default collector, as the web's.
const defaultAnalyticsBaseUrl = 'https://a.studio-vaai.com';

/// A product added to the cart or ordered, by its `productId` as the client API
/// names it (not the storefront's product ID) and the variant's foreign IDs by
/// axis (`size`, `colorway`, and any other axis).
/// Analytics sends the product ID, the `size`, and the `length` or `style`
/// where the variant has one.
final class CommerceAnalyticsEvent {
  const CommerceAnalyticsEvent({required this.productId, required this.foreignIds});

  final String productId;
  final Map<String, String> foreignIds;
}

/// What analytics observes: a try-on experience, which `TryOnExperience` is.
abstract interface class AnalyticsSource {
  /// The experience's facts, as the core reports them.
  Stream<ExperienceEvent> get events;
}

/// studio vaai analytics for the try-on, the counterpart of the web SDK's
/// `createTryOnAnalytics` (`@studio-vaai/core/analytics`). The SDK core
/// keeps the events of one opening of the try-on as one visit, with a random
/// ID kept in memory only, and sends it when the try-on closes and whenever
/// the app goes to the background. It sends with the shop's public client
/// key, never with the shopper's session.
///
/// Pass it as a `StudioVaaiTryOn`'s `analytics` to observe the experience;
/// report the shop's own facts with [entrypointImpression], [cartItemAdded],
/// [orderPlaced] and [experimentAssigned]. Nothing is sent unless `enabled()`
/// holds. Sending is best effort.
abstract interface class TryOnAnalytics {
  /// Records the visits of [source], a `TryOnExperience`; call the returned
  /// function to stop. A `StudioVaaiTryOn` given this analytics does it for
  /// you.
  void Function() observe(AnalyticsSource source);

  /// The try-on entry point (a button, a badge) was shown for a product.
  void entrypointImpression(String productId, String entry);

  /// The shop's cart confirmed the item. It joins the visit of the same
  /// product while the app holds it, and is sent alone otherwise.
  void cartItemAdded(CommerceAnalyticsEvent event);

  /// The shop confirmed the order: one call per ordered variant. It joins a
  /// visit as a cart addition does.
  void orderPlaced(CommerceAnalyticsEvent event);

  /// The shopper's assignment in the try-on experiment.
  void experimentAssigned(bool enabled);

  /// Sends the visit if it grew, then stops sending. Events already happening
  /// are still part of it, among them the final ones of an experience
  /// disposed in the same frame.
  void dispose();
}

/// Creates [TryOnAnalytics] for the shop's public [clientApiKey].
TryOnAnalytics createTryOnAnalytics({
  required String clientApiKey,
  required bool Function() enabled,
  String baseUrl = defaultAnalyticsBaseUrl,
  HttpTransport? transport,
}) => _TryOnAnalytics(
  clientApiKey: clientApiKey,
  enabled: enabled,
  baseUrl: baseUrl,
  transport: transport,
);

/// The host's monotonic clock: never set back like the device clock.
final _monotonic = Stopwatch()..start();

/// A random UUID version 4, or null when none can be made: what needs it is
/// then dropped.
String? _uuid4() {
  try {
    final random = Random.secure();
    final bytes = [for (var i = 0; i < 16; i++) random.nextInt(256)];
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    final hex = [for (final b in bytes) b.toRadixString(16).padLeft(2, '0')].join();
    return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-'
        '${hex.substring(16, 20)}-${hex.substring(20)}';
  } catch (_) {
    // Analytics is best effort, also without a secure random source.
    return null;
  }
}

/// Sends the visit when the app goes to the background: the page is hidden.
final class _Lifecycle with WidgetsBindingObserver {
  _Lifecycle(this.hidden);

  final void Function() hidden;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.hidden || state == AppLifecycleState.paused) hidden();
  }
}

final class _TryOnAnalytics implements TryOnAnalytics {
  _TryOnAnalytics({
    required this._clientApiKey,
    required this.enabled,
    required this._baseUrl,
    this._transport,
  });

  final bool Function() enabled;
  final String _clientApiKey;
  final String _baseUrl;
  final HttpTransport? _transport;
  final _inFlight = <Future<void>>{};
  IoHttpTransport? _ownTransport;
  core.TryOnAnalyticsCore? _core;
  bool _disposed = false;
  bool _releasing = false;

  /// The core's analytics, made when first needed and kept until [dispose].
  core.TryOnAnalyticsCore? get _analytics {
    if (_disposed) return null;
    return _core ??= core.TryOnAnalyticsCore(
      baseUrl: _baseUrl,
      clientApiKey: _clientApiKey,
      host: _Host(this),
    );
  }

  Future<void> _deliver(HttpRequest request) async {
    try {
      final transport = _transport ?? (_ownTransport ??= IoHttpTransport());
      await transport.send(request);
    } catch (_) {
      // Analytics is best effort, is not retried and never delays the shop.
    }
  }

  /// Starts sending one of the core's requests, as it is, and returns.
  void _send(HttpRequest request) {
    late final Future<void> work;
    work = _deliver(request).whenComplete(() => _inFlight.remove(work));
    _inFlight.add(work);
  }

  @override
  void Function() observe(AnalyticsSource source) {
    final subscription = source.events.listen((event) => _analytics?.experience(event: event));
    final lifecycle = _Lifecycle(() => _analytics?.hidden());
    // The app may observe before it runs a widget: make sure a binding is there.
    final binding = WidgetsFlutterBinding.ensureInitialized()..addObserver(lifecycle);
    return () {
      unawaited(subscription.cancel());
      binding.removeObserver(lifecycle);
    };
  }

  @override
  void entrypointImpression(String productId, String entry) {
    _analytics?.entrypointShown(productId: productId, entry: entry);
  }

  @override
  void cartItemAdded(CommerceAnalyticsEvent event) {
    _analytics?.cartItemAdded(productId: event.productId, foreignIds: event.foreignIds);
  }

  @override
  void orderPlaced(CommerceAnalyticsEvent event) {
    _analytics?.orderPlaced(productId: event.productId, foreignIds: event.foreignIds);
  }

  @override
  void experimentAssigned(bool enabled) {
    _analytics?.experimentAssigned(enabled: enabled);
  }

  @override
  void dispose() {
    if (_disposed || _releasing) return;
    _releasing = true;
    // Include final synchronous experience events from the same frame.
    scheduleMicrotask(() {
      // The app or the try-on goes away: the last chance to send the visit.
      final analytics = _core;
      _disposed = true;
      _core = null;
      if (analytics != null) {
        analytics.end();
        // Frees the core, and with it the host it holds.
        analytics.dispose();
      }
      unawaited(_release());
    });
  }

  Future<void> _release() async {
    await Future.wait([..._inFlight]);
    _ownTransport?.close();
  }
}

/// What the core asks the app for. [dispose] frees the core, which drops it.
final class _Host implements core.AnalyticsHost {
  _Host(this._analytics);

  final _TryOnAnalytics _analytics;

  @override
  double nowMs() => _monotonic.elapsedMilliseconds.toDouble();

  @override
  String? randomUuid() => _uuid4();

  @override
  bool enabled() => _analytics.enabled();

  @override
  void send(HttpRequest request) => _analytics._send(request);
}
