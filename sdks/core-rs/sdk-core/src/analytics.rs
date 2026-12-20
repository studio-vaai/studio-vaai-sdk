//! The try-on's analytics: the `analytics` crate's visits, sent by the host
//! to `POST /events`.
//!
//! The crate is a pure reducer. This object gives it what only the host has,
//! through [`AnalyticsHost`]: the time, random IDs, the shop's switch, and
//! sending.

use std::collections::HashMap;
use std::sync::{Arc, Mutex, PoisonError};

use analytics::{Analytics, CommerceItem, FreshIds, Input, InputKind, RandomId};
use api::{HttpRequest, RequestContext, VisitMessage};
use state_machine::MonotonicMillis;
use state_machine::runtime::experience_events::ExperienceEvent;

/// What only the host has, which analytics asks for on each input. Every
/// call is synchronous and returns at once.
#[uniffi::export(with_foreign)]
pub trait AnalyticsHost: Send + Sync {
    /// Now, on the host's monotonic clock, in milliseconds since any fixed
    /// point: never set back like the device clock.
    fn now_ms(&self) -> f64;
    /// A fresh random UUID v4, drawn for this alone; none when the host has
    /// no random source. Any other value counts as none.
    fn random_uuid(&self) -> Option<String>;
    /// Whether the shop has analytics on. Off drops the visit and sends
    /// nothing, whatever the input.
    fn enabled(&self) -> bool;
    /// Sends the request now and returns at once, without waiting for an
    /// answer, so it still leaves while the page is hidden or closing.
    fn send(&self, request: HttpRequest);
}

/// The visits of one analytics object, sent through its host.
///
/// The requests carry only the collector's key and the API version: no
/// credentials, no bearer token and no client version, whatever the host
/// sends to the try-on API.
#[derive(uniffi::Object)]
pub struct TryOnAnalyticsCore {
    context: RequestContext,
    host: Arc<dyn AnalyticsHost>,
    analytics: Mutex<Analytics>,
}

#[uniffi::export]
impl TryOnAnalyticsCore {
    /// The analytics of one shop, sending to the collector at `base_url`
    /// through `host`.
    #[uniffi::constructor]
    pub fn new(
        base_url: String,
        client_api_key: String,
        host: Arc<dyn AnalyticsHost>,
    ) -> Arc<Self> {
        Arc::new(Self {
            context: RequestContext {
                base_url,
                client_api_key,
                api_version: api::api_version(),
                client_version: String::new(),
                bearer_token: None,
            },
            host,
            analytics: Mutex::new(Analytics::new()),
        })
    }

    /// A fact of the experience.
    pub fn experience(&self, event: ExperienceEvent) {
        self.handle(InputKind::Experience(event));
    }

    /// The shop's cart confirmed an item: its product, and the variant's
    /// item on each axis.
    pub fn cart_item_added(&self, product_id: String, foreign_ids: HashMap<String, String>) {
        self.handle(InputKind::CartItemAdded(commerce(product_id, foreign_ids)));
    }

    /// The shop confirmed an order of one variant.
    pub fn order_placed(&self, product_id: String, foreign_ids: HashMap<String, String>) {
        self.handle(InputKind::OrderPlaced(commerce(product_id, foreign_ids)));
    }

    /// The shop showed the try-on's entry point.
    pub fn entrypoint_shown(&self, product_id: String, entry: String) {
        self.handle(InputKind::EntrypointShown { product_id, entry });
    }

    /// The shop put the shopper into an arm of the try-on experiment.
    pub fn experiment_assigned(&self, enabled: bool) {
        self.handle(InputKind::ExperimentAssigned { enabled });
    }

    /// The page was hidden, or the app went to the background.
    pub fn hidden(&self) {
        self.handle(InputKind::Hidden);
    }

    /// The analytics ends: the visit goes out if it grew, and nothing is
    /// recorded after. Not `dispose`, which frees the object in Dart.
    pub fn end(&self) {
        self.handle(InputKind::Dispose);
    }
}

impl TryOnAnalyticsCore {
    /// Asks the host first, runs the reducer under its lock, and sends after
    /// the lock is released: no host code runs under it, so none can
    /// deadlock or re-enter the reducer.
    fn handle(&self, kind: InputKind) {
        // A spare ID for a visit this input may open, and one for an event it
        // may record; the reducer ignores what it does not use.
        let input = Input {
            now: monotonic(self.host.now_ms()),
            enabled: self.host.enabled(),
            ids: FreshIds {
                visit: self.random_id(),
                event: self.random_id(),
            },
            kind,
        };
        let messages = self
            .analytics
            .lock()
            .unwrap_or_else(PoisonError::into_inner)
            .handle(input);
        for message in &messages {
            self.host.send(self.request(message));
        }
    }

    fn random_id(&self) -> Option<RandomId> {
        self.host.random_uuid().as_deref().and_then(RandomId::parse)
    }

    fn request(&self, message: &VisitMessage) -> HttpRequest {
        api::send_visit_request(&self.context, message)
            .expect("a visit message, of the contract's types, serializes to JSON")
    }
}

/// The host's clock as the state machine's time value: whole milliseconds,
/// none before zero.
fn monotonic(now_ms: f64) -> MonotonicMillis {
    // `as` saturates, and takes NaN to 0.
    MonotonicMillis(now_ms.max(0.0) as u64)
}

fn commerce(product_id: String, foreign_ids: HashMap<String, String>) -> CommerceItem {
    CommerceItem {
        product_id,
        foreign_ids: foreign_ids.into_iter().collect(),
    }
}

#[cfg(test)]
mod tests {
    use std::collections::VecDeque;

    use super::*;
    use state_machine::runtime::experience_events::ExperienceFact;
    use state_machine::{JourneyEntry, JourneyEvent, JourneyStep, ProductId};

    const VISIT: &str = "6f9619ff-8b86-4011-b42d-00cf4fc964ff";
    const EVENT: &str = "1b4e28ba-2fa1-41d2-883f-0016d3cca427";

    /// A host that hands out the IDs it is given, in order, and records what
    /// it is asked to send.
    #[derive(Default)]
    struct TestHost {
        ids: Mutex<VecDeque<String>>,
        sent: Mutex<Vec<HttpRequest>>,
    }

    impl TestHost {
        /// The IDs the next call draws: a visit's, then an event's.
        fn draws(&self, visit: &str, event: &str) {
            let mut ids = self.ids.lock().unwrap();
            ids.push_back(visit.to_owned());
            ids.push_back(event.to_owned());
        }

        fn take(&self) -> Vec<HttpRequest> {
            std::mem::take(&mut self.sent.lock().unwrap())
        }
    }

    impl AnalyticsHost for TestHost {
        fn now_ms(&self) -> f64 {
            0.0
        }

        fn random_uuid(&self) -> Option<String> {
            self.ids.lock().unwrap().pop_front()
        }

        fn enabled(&self) -> bool {
            true
        }

        fn send(&self, request: HttpRequest) {
            self.sent.lock().unwrap().push(request);
        }
    }

    fn core(base_url: &str) -> (Arc<TryOnAnalyticsCore>, Arc<TestHost>) {
        let host = Arc::new(TestHost::default());
        let core = TryOnAnalyticsCore::new(base_url.into(), "key-1".into(), host.clone());
        (core, host)
    }

    fn journey(event: JourneyEvent) -> ExperienceEvent {
        ExperienceEvent {
            product_id: ProductId(uuid_from(7)),
            step: JourneyStep::Intro,
            fact: ExperienceFact::Journey { event },
        }
    }

    fn opened() -> ExperienceEvent {
        journey(JourneyEvent::Opened {
            entry: JourneyEntry::default(),
        })
    }

    fn uuid_from(n: u8) -> uuid::Uuid {
        uuid::Uuid::from_bytes([n; 16])
    }

    /// What leaves for `/events`, exactly: the request, its headers, no
    /// credentials, and only identifiers the host drew.
    #[test]
    fn sends_a_visit_with_the_collectors_key_and_nothing_else() {
        let (core, host) = core("https://a.example.com/");
        host.draws(VISIT, EVENT);
        core.experience(opened());
        assert!(host.take().is_empty());
        let other = "0b8e5a3c-7d2f-4e61-9a4b-5c3d2e1f0a9b";
        host.draws(other, other);
        core.experience(journey(JourneyEvent::Closed {
            step: Some(JourneyStep::Intro),
            presented: None,
        }));
        let [request] = &host.take()[..] else {
            panic!("the closing sends the visit");
        };

        assert_eq!(request.method, "POST");
        assert_eq!(request.url, "https://a.example.com/events");
        assert!(!request.with_credentials);
        let mut headers: Vec<(&str, &str)> = request
            .headers
            .iter()
            .map(|header| (header.name.as_str(), header.value.as_str()))
            .collect();
        headers.sort_unstable();
        let version = api::api_version();
        assert_eq!(
            headers,
            [
                ("Accept", "application/json, application/problem+json"),
                ("Content-Type", "application/json"),
                ("X-Api-Version", version.as_str()),
                ("X-Client-Api-Key", "key-1"),
            ]
        );

        let body: serde_json::Value =
            serde_json::from_slice(request.body.as_deref().unwrap()).unwrap();
        assert_eq!(body["id"], VISIT);
        assert_eq!(body["age"], 0);
        let ids: Vec<&str> = body["events"]
            .as_array()
            .unwrap()
            .iter()
            .map(|event| event["id"].as_str().unwrap())
            .collect();
        assert_eq!(ids, [EVENT, other]);
        let mut keys: Vec<&str> = body
            .as_object()
            .unwrap()
            .keys()
            .map(String::as_str)
            .collect();
        keys.sort_unstable();
        assert_eq!(keys, ["age", "events", "id"]);
    }

    /// The state machine mints its identifiers as UUID v8 from the
    /// session's seed: none of them passes for a visit's or an event's.
    #[test]
    fn takes_no_identifier_that_is_not_a_random_v4() {
        let (core, host) = core("https://a.example.com");
        let minted = "1b4e28ba-2fa1-81d2-883f-0016d3cca427";
        host.draws(minted, minted);
        core.experience(opened());
        host.draws(minted, minted);
        core.experiment_assigned(true);
        assert!(host.take().is_empty());
        host.draws(VISIT, EVENT);
        core.hidden();
        assert!(host.take().is_empty(), "no visit was opened");
        host.draws(minted, EVENT);
        core.experiment_assigned(true);
        let [request] = &host.take()[..] else {
            panic!("an event alone needs only its own identifier");
        };
        let body: serde_json::Value =
            serde_json::from_slice(request.body.as_deref().unwrap()).unwrap();
        assert_eq!(body["events"][0]["id"], EVENT);
    }

    /// A host that calls back into the core from `send` or `enabled` cannot
    /// deadlock it: no host code runs under the reducer's lock.
    #[test]
    fn runs_no_host_code_under_its_lock() {
        struct Reentrant {
            core: Mutex<Option<Arc<TryOnAnalyticsCore>>>,
            sent: Mutex<usize>,
        }
        impl AnalyticsHost for Reentrant {
            fn now_ms(&self) -> f64 {
                0.0
            }
            fn random_uuid(&self) -> Option<String> {
                Some(EVENT.to_owned())
            }
            fn enabled(&self) -> bool {
                true
            }
            fn send(&self, _: HttpRequest) {
                *self.sent.lock().unwrap() += 1;
                // Re-enters the core while it sends, once.
                let core = self.core.lock().unwrap().take();
                if let Some(core) = core {
                    core.experiment_assigned(false);
                }
            }
        }
        let host = Arc::new(Reentrant {
            core: Mutex::new(None),
            sent: Mutex::new(0),
        });
        let core =
            TryOnAnalyticsCore::new("https://a.example.com".into(), "k".into(), host.clone());
        *host.core.lock().unwrap() = Some(core.clone());
        core.experiment_assigned(true);
        assert_eq!(*host.sent.lock().unwrap(), 2);
    }
}
