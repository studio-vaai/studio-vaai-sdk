//! What the collector receives for a scripted journey: the cases the web and
//! Flutter senders shared before analytics moved into the core.

use analytics::{
    Analytics, CommerceItem, FreshIds, Input, InputKind, MAX_BYTES, MAX_EVENTS, RandomId,
};
use api::VisitMessage;
use serde_json::{Value, json};
use state_machine::runtime::experience_events::{ExperienceEvent, ExperienceFact};
use state_machine::{
    AxisKey, BackendError, BodyEvent, BodyId, BodyRevision, CartRequest, DetachedStage,
    DeviceError, DeviceRecoveryEvent, ForeignId, ForeignIds, HeightCm, InteractionToken,
    JourneyEntry, JourneyEvent, JourneyStep, MediaId, MonotonicMillis, OperationId, Photo,
    PhotoEvent, PhotoRejection, PhotoSource, PresentedResult, ProductId, RefusalReason, TryOnId,
    TryOnRequestFailure, TryOnRequestId, TryOnRequestOrigin, UncertainWork, Variant, VariantId,
    WaitThreshold, WaitedWork,
};
use uuid::Uuid;

/// The nth UUID version 4 of a test.
fn uuid(n: u32) -> Uuid {
    Uuid::parse_str(&format!("00000000-0000-4000-8000-{n:012}")).unwrap()
}

fn product(n: u32) -> ProductId {
    ProductId(uuid(100 + n))
}

fn variant_id(n: u32) -> VariantId {
    VariantId(uuid(200 + n))
}

fn foreign_ids(items: &[(&str, &str)]) -> ForeignIds {
    items
        .iter()
        .map(|(axis, item)| (AxisKey::from(*axis), ForeignId::from(*item)))
        .collect()
}

/// A scripted host: its clock, the shop's switch, and the IDs it draws.
struct Host {
    analytics: Analytics,
    now: MonotonicMillis,
    enabled: bool,
    drawn: u32,
    sent: Vec<VisitMessage>,
}

impl Host {
    fn new() -> Self {
        Self {
            analytics: Analytics::new(),
            now: MonotonicMillis(0),
            enabled: true,
            drawn: 0,
            sent: Vec::new(),
        }
    }

    fn input(&mut self, kind: InputKind) {
        self.drawn += 2;
        let ids = FreshIds {
            visit: RandomId::new(uuid(10_000 + self.drawn)),
            event: RandomId::new(uuid(10_001 + self.drawn)),
        };
        let input = Input {
            now: self.now,
            enabled: self.enabled,
            ids,
            kind,
        };
        self.sent.extend(self.analytics.handle(input));
    }

    fn wait(&mut self, seconds: u64) {
        self.now.0 += seconds * 1000;
    }

    fn fact(&mut self, product_id: ProductId, step: JourneyStep, fact: ExperienceFact) {
        self.input(InputKind::Experience(ExperienceEvent {
            product_id,
            step,
            fact,
        }));
    }

    fn journey(&mut self, product_id: ProductId, step: JourneyStep, event: JourneyEvent) {
        self.fact(product_id, step, ExperienceFact::Journey { event });
    }

    fn open(&mut self, product_id: ProductId, entry: Option<&str>) {
        let entry = JourneyEntry {
            entry: entry.map(str::to_owned),
            subentry: None,
        };
        self.journey(
            product_id,
            JourneyStep::Intro,
            JourneyEvent::Opened { entry },
        );
    }

    fn close(&mut self, product_id: ProductId, step: JourneyStep) {
        self.journey(
            product_id,
            step,
            JourneyEvent::Closed {
                step: Some(step),
                presented: None,
            },
        );
    }

    fn cart(&mut self, product_id: &str, items: &[(&str, &str)]) {
        self.input(InputKind::CartItemAdded(commerce(product_id, items)));
    }

    fn order(&mut self, product_id: &str, items: &[(&str, &str)]) {
        self.input(InputKind::OrderPlaced(commerce(product_id, items)));
    }

    /// The messages sent so far, as the collector reads them, without
    /// their random IDs; then forgets them.
    fn take(&mut self) -> Vec<Value> {
        std::mem::take(&mut self.sent)
            .iter()
            .map(without_ids)
            .collect()
    }
}

fn commerce(product_id: &str, items: &[(&str, &str)]) -> CommerceItem {
    CommerceItem {
        product_id: product_id.to_owned(),
        foreign_ids: items
            .iter()
            .map(|(axis, item)| ((*axis).to_owned(), (*item).to_owned()))
            .collect(),
    }
}

fn json_of(message: &VisitMessage) -> Value {
    serde_json::from_slice(&serde_json::to_vec(message).unwrap()).unwrap()
}

/// A message without its random IDs, which other tests check: whether it
/// belongs to a visit, its age, and its events.
fn without_ids(message: &VisitMessage) -> Value {
    let mut value = json_of(message);
    let object = value.as_object_mut().unwrap();
    let visit = object.remove("id").is_some();
    object.insert("visit".into(), json!(visit));
    for event in object["events"].as_array_mut().unwrap() {
        assert!(
            event.as_object_mut().unwrap().remove("id").is_some(),
            "every event has its ID"
        );
    }
    value
}

fn event_ids(message: &VisitMessage) -> Vec<String> {
    json_of(message)["events"]
        .as_array()
        .unwrap()
        .iter()
        .map(|event| event["id"].as_str().unwrap().to_owned())
        .collect()
}

const SHIRT: u32 = 1;
const TROUSERS: &str = "trousers-1";

fn operation() -> OperationId {
    OperationId(uuid(1))
}

fn photo(source: PhotoSource) -> Photo {
    Photo {
        media: MediaId(uuid(2)),
        source,
    }
}

fn request(n: u32) -> TryOnRequestId {
    TryOnRequestId(uuid(300 + n))
}

/// The core heard that `work` still ran at `threshold`.
fn waited(work: WaitedWork, threshold: WaitThreshold) -> ExperienceFact {
    ExperienceFact::OperationWaited { work, threshold }
}

#[test]
fn sends_one_opening_as_one_visit_and_late_commerce_with_it() {
    let shirt = product(SHIRT);
    let (small, medium) = (variant_id(1), variant_id(2));
    let small_ids = foreign_ids(&[("size", "S"), ("colorway", "blue")]);
    let medium_ids = foreign_ids(&[("size", "M"), ("colorway", "blue")]);
    let shirt_id = shirt.to_string();
    let mut host = Host::new();

    host.input(InputKind::EntrypointShown {
        product_id: shirt_id.clone(),
        entry: "product-page".into(),
    });
    host.input(InputKind::ExperimentAssigned { enabled: true });
    host.order(&shirt_id, &[("size", "M"), ("colorway", "blue")]);
    host.open(shirt, Some("pdp-button"));
    host.journey(
        shirt,
        JourneyStep::Intro,
        JourneyEvent::StepChanged { previous: None },
    );
    host.wait(4);
    host.fact(shirt, JourneyStep::Intro, ExperienceFact::ConsentGranted);
    host.journey(
        shirt,
        JourneyStep::Intro,
        JourneyEvent::PhotoSourceStarted {
            source: PhotoSource::Library,
            origin: JourneyStep::Intro,
        },
    );
    host.input(InputKind::Hidden);
    host.wait(3);
    host.journey(
        shirt,
        JourneyStep::Intro,
        JourneyEvent::PhotoSourceCancelled {
            source: PhotoSource::Library,
            origin: JourneyStep::Intro,
        },
    );
    host.journey(
        shirt,
        JourneyStep::Camera,
        JourneyEvent::PhotoSourceStarted {
            source: PhotoSource::Camera,
            origin: JourneyStep::Intro,
        },
    );
    let failed = DeviceError::Failed;
    host.fact(
        shirt,
        JourneyStep::Camera,
        ExperienceFact::DeviceRecovery {
            event: DeviceRecoveryEvent::CameraAcquireFailed { error: failed },
        },
    );
    host.fact(
        shirt,
        JourneyStep::Camera,
        ExperienceFact::DeviceRecovery {
            event: DeviceRecoveryEvent::CaptureFailed { error: failed },
        },
    );
    host.fact(
        shirt,
        JourneyStep::Intro,
        ExperienceFact::DeviceRecovery {
            event: DeviceRecoveryEvent::PickerFailed { error: failed },
        },
    );
    host.fact(
        shirt,
        JourneyStep::Intro,
        ExperienceFact::DeviceRecovery {
            event: DeviceRecoveryEvent::PickerCancelled,
        },
    );
    host.journey(
        shirt,
        JourneyStep::PhotoUpload,
        JourneyEvent::PhotoProcessing {
            source: PhotoSource::Camera,
        },
    );
    // Alone, and never in the visit.
    host.fact(
        shirt,
        JourneyStep::PhotoUpload,
        waited(WaitedWork::Photo, WaitThreshold::Slow),
    );
    host.fact(
        shirt,
        JourneyStep::PhotoRejected,
        ExperienceFact::Photo {
            event: PhotoEvent::Rejected {
                operation: operation(),
                photo: photo(PhotoSource::Camera),
                reason: PhotoRejection::NoHumanDetected,
            },
            timed_out: false,
        },
    );
    host.fact(
        shirt,
        JourneyStep::PhotoUpload,
        ExperienceFact::Photo {
            event: PhotoEvent::Failed {
                operation: operation(),
                photo: photo(PhotoSource::Library),
                error: BackendError::Internal,
            },
            timed_out: false,
        },
    );
    host.fact(
        shirt,
        JourneyStep::PhotoUpload,
        ExperienceFact::OperationUncertain {
            work: UncertainWork::Photo,
            timed_out: false,
        },
    );
    host.fact(
        shirt,
        JourneyStep::PhotoUpload,
        ExperienceFact::Photo {
            event: PhotoEvent::Committed {
                operation: operation(),
                body_id: BodyId(uuid(3)),
                photo: photo(PhotoSource::Library),
            },
            timed_out: false,
        },
    );
    host.wait(5);
    host.journey(
        shirt,
        JourneyStep::Height,
        JourneyEvent::StepChanged {
            previous: Some(JourneyStep::PhotoUpload),
        },
    );
    host.fact(
        shirt,
        JourneyStep::Height,
        ExperienceFact::Height {
            event: BodyEvent::SetHeightFailed {
                operation: operation(),
                height: HeightCm(170.0),
                error: BackendError::Internal,
            },
            timed_out: false,
        },
    );
    host.fact(
        shirt,
        JourneyStep::Height,
        ExperienceFact::OperationUncertain {
            work: UncertainWork::Height,
            timed_out: false,
        },
    );
    host.fact(
        shirt,
        JourneyStep::Height,
        ExperienceFact::Height {
            event: BodyEvent::HeightSet {
                operation: operation(),
                revision: BodyRevision(1),
            },
            timed_out: false,
        },
    );
    host.fact(
        shirt,
        JourneyStep::Height,
        ExperienceFact::SizesEvaluated {
            recommended: Some(Variant {
                id: medium,
                foreign_ids: medium_ids.clone(),
            }),
            refused: vec![
                Variant {
                    id: variant_id(9),
                    foreign_ids: foreign_ids(&[("size", "XS")]),
                },
                Variant {
                    id: small,
                    foreign_ids: small_ids.clone(),
                },
                Variant {
                    id: variant_id(8),
                    foreign_ids: foreign_ids(&[("size", "S"), ("colorway", "red")]),
                },
            ],
            no_suitable_size: false,
        },
    );
    let selection = JourneyStep::VariantSelection;
    host.journey(
        shirt,
        selection,
        JourneyEvent::StepChanged {
            previous: Some(JourneyStep::Height),
        },
    );
    host.journey(
        shirt,
        selection,
        JourneyEvent::VariantChanged {
            variant_id: small,
            foreign_ids: small_ids.clone(),
        },
    );
    host.wait(2);
    host.fact(
        shirt,
        selection,
        ExperienceFact::TryOnRequested {
            request_id: request(1),
            variant_id: small,
            origin: TryOnRequestOrigin::Shopper,
            foreign_ids: small_ids,
        },
    );
    host.fact(
        shirt,
        selection,
        ExperienceFact::TryOnRefused {
            request_id: request(1),
            variant_id: small,
            reason: RefusalReason::GarmentTooSmall,
        },
    );
    host.journey(
        shirt,
        selection,
        JourneyEvent::VariantChanged {
            variant_id: medium,
            foreign_ids: medium_ids.clone(),
        },
    );
    let requested = |n, origin| ExperienceFact::TryOnRequested {
        request_id: request(n),
        variant_id: medium,
        origin,
        foreign_ids: medium_ids.clone(),
    };
    host.fact(
        shirt,
        JourneyStep::TryOn,
        requested(2, TryOnRequestOrigin::Automatic),
    );
    host.fact(
        shirt,
        JourneyStep::TryOn,
        ExperienceFact::TryOnStarted {
            request_id: request(2),
            variant_id: medium,
            origin: TryOnRequestOrigin::Automatic,
        },
    );
    host.fact(
        shirt,
        JourneyStep::TryOn,
        ExperienceFact::TryOnUncertain {
            variant_id: medium,
            timed_out: false,
        },
    );
    host.fact(
        shirt,
        JourneyStep::TryOn,
        waited(WaitedWork::TryOn, WaitThreshold::Deadline),
    );
    host.fact(
        shirt,
        JourneyStep::TryOn,
        ExperienceFact::TryOnFailed {
            request_id: request(2),
            variant_id: medium,
            failure: TryOnRequestFailure::Backend {
                error: BackendError::Internal,
            },
            timed_out: false,
        },
    );
    host.fact(
        shirt,
        JourneyStep::TryOn,
        requested(3, TryOnRequestOrigin::Shopper),
    );
    host.fact(
        shirt,
        JourneyStep::TryOn,
        ExperienceFact::TryOnStarted {
            request_id: request(3),
            variant_id: medium,
            origin: TryOnRequestOrigin::Shopper,
        },
    );
    // Answered from earlier try-ons: no start.
    host.fact(
        shirt,
        JourneyStep::TryOn,
        requested(4, TryOnRequestOrigin::Shopper),
    );
    host.fact(
        shirt,
        JourneyStep::TryOn,
        ExperienceFact::TryOnDetached {
            request_id: request(4),
            variant_id: medium,
            stage: DetachedStage::Waiting,
        },
    );
    let try_on = TryOnId(uuid(4));
    host.fact(
        shirt,
        JourneyStep::TryOn,
        ExperienceFact::TryOnRendered {
            variant_id: medium,
            try_on_id: try_on,
        },
    );
    host.fact(
        shirt,
        JourneyStep::TryOn,
        ExperienceFact::TryOnResolved {
            request_id: request(3),
            variant_id: medium,
            try_on_id: try_on,
        },
    );
    host.journey(
        shirt,
        JourneyStep::TryOn,
        JourneyEvent::ImagePresented {
            result: PresentedResult {
                try_on_id: try_on,
                variant_id: medium,
            },
            foreign_ids: Some(foreign_ids(&[("size", "M"), ("colorway", "blue")])),
        },
    );
    host.fact(
        shirt,
        JourneyStep::TryOn,
        ExperienceFact::AddToCartRequested {
            request: CartRequest {
                token: InteractionToken(uuid(5)),
                product_id: shirt,
                try_on_id: try_on,
                variant_id: medium,
                foreign_ids: medium_ids.clone(),
            },
        },
    );
    host.cart(&shirt_id, &[("size", "M"), ("colorway", "blue")]);
    host.wait(6);
    host.close(shirt, JourneyStep::TryOn);
    host.wait(1);
    host.cart(&shirt_id, &[("size", "M"), ("colorway", "blue")]);
    host.cart(TROUSERS, &[("size", "32")]);
    host.order(&shirt_id, &[("size", "M"), ("colorway", "blue")]);
    host.order(TROUSERS, &[("size", "32")]);
    // No size: not sent at all.
    host.order(&shirt_id, &[("colorway", "blue")]);

    let m = |id: VariantId, size: &str| json!({ "variant-id": id.to_string(), "size": size });
    let shirt_m = json!({ "product-id": shirt_id, "size": "M" });
    let opening = [
        json!({ "name": "view-opened", "at": 0, "data": { "product-id": shirt_id, "entry": "pdp-button" } }),
        json!({ "name": "intro-shown", "at": 0 }),
        json!({ "name": "consent-granted", "at": 4 }),
        json!({ "name": "photo-source-opened", "at": 4, "data": { "source": "library" } }),
    ];
    let mut journey = opening.to_vec();
    journey.extend([
        json!({ "name": "photo-source-cancelled", "at": 7, "data": { "source": "library" } }),
        json!({ "name": "photo-source-opened", "at": 7, "data": { "source": "camera" } }),
        json!({ "name": "photo-source-failed", "at": 7, "data": { "source": "camera", "reason": "error" } }),
        json!({ "name": "photo-source-failed", "at": 7, "data": { "source": "camera", "reason": "error" } }),
        json!({ "name": "photo-source-failed", "at": 7, "data": { "source": "library", "reason": "error" } }),
        json!({ "name": "photo-submitted", "at": 7, "data": { "source": "camera" } }),
        json!({ "name": "photo-rejected", "at": 7, "data": { "source": "camera" } }),
        json!({ "name": "photo-failed", "at": 7, "data": { "reason": "error" } }),
        json!({ "name": "photo-failed", "at": 7, "data": { "reason": "unknown-outcome" } }),
        json!({ "name": "photo-accepted", "at": 7, "data": { "source": "library" } }),
        json!({ "name": "height-step-shown", "at": 12 }),
        json!({ "name": "height-failed", "at": 12, "data": { "reason": "error" } }),
        json!({ "name": "height-failed", "at": 12, "data": { "reason": "unknown-outcome" } }),
        json!({ "name": "height-set", "at": 12 }),
        json!({ "name": "sizes-evaluated", "at": 12, "data": { "product-id": shirt_id, "recommended-size": "M", "refused-sizes": ["XS", "S"] } }),
        json!({ "name": "variant-selection-shown", "at": 12 }),
        json!({ "name": "variant-changed", "at": 12, "data": m(small, "S") }),
        json!({ "name": "try-on-refused", "at": 14, "data": { "variant-id": small.to_string(), "size": "S", "reason": "fit-gate" } }),
        json!({ "name": "variant-changed", "at": 14, "data": m(medium, "M") }),
        json!({ "name": "try-on-started", "at": 14, "data": { "variant-id": medium.to_string(), "size": "M", "origin": "automatic" } }),
        json!({ "name": "try-on-failed", "at": 14, "data": { "variant-id": medium.to_string(), "size": "M", "reason": "unknown-outcome" } }),
        json!({ "name": "try-on-failed", "at": 14, "data": { "variant-id": medium.to_string(), "size": "M", "reason": "error" } }),
        json!({ "name": "try-on-started", "at": 14, "data": { "variant-id": medium.to_string(), "size": "M", "origin": "shopper" } }),
        json!({ "name": "try-on-result-shown", "at": 14, "data": m(medium, "M") }),
        json!({ "name": "cart-item-add-requested", "at": 14, "data": m(medium, "M") }),
        json!({ "name": "cart-item-added", "at": 14, "data": shirt_m }),
        json!({ "name": "view-closed", "at": 20, "data": { "step": "try-on" } }),
    ]);
    let closed = journey.clone();
    journey.push(json!({ "name": "cart-item-added", "at": 21, "data": shirt_m }));
    let with_cart = journey.clone();
    journey.push(json!({ "name": "order-placed", "at": 21, "data": shirt_m }));
    assert_eq!(
        host.take(),
        vec![
            json!({ "visit": false, "events": [{ "name": "entrypoint-shown", "data": { "product-id": shirt_id, "entry": "product-page" } }] }),
            json!({ "visit": false, "events": [{ "name": "experiment-assigned", "data": { "experiment": "try-on-enabled", "variant": "enabled" } }] }),
            json!({ "visit": false, "events": [{ "name": "order-placed", "data": shirt_m }] }),
            json!({ "visit": true, "age": 4, "events": opening }),
            json!({ "visit": false, "events": [{ "name": "operation-timing", "data": { "work": "photo", "threshold": "slow" } }] }),
            json!({ "visit": false, "events": [{ "name": "operation-timing", "data": { "work": "try-on", "threshold": "deadline" } }] }),
            json!({ "visit": true, "age": 20, "events": closed }),
            json!({ "visit": true, "age": 21, "events": with_cart }),
            json!({ "visit": false, "events": [{ "name": "cart-item-added", "data": { "product-id": TROUSERS, "size": "32" } }] }),
            json!({ "visit": true, "age": 21, "events": journey }),
            json!({ "visit": false, "events": [{ "name": "order-placed", "data": { "product-id": TROUSERS, "size": "32" } }] }),
        ]
    );
}

#[test]
fn keeps_each_event_id_in_every_copy_and_each_visit_its_own_id() {
    let shirt = product(SHIRT);
    let mut host = Host::new();
    host.open(shirt, None);
    host.input(InputKind::Hidden);
    host.fact(shirt, JourneyStep::Intro, ExperienceFact::ConsentGranted);
    host.close(shirt, JourneyStep::Intro);
    host.open(shirt, None);
    host.close(shirt, JourneyStep::Intro);
    let sent = std::mem::take(&mut host.sent);
    assert_eq!(sent.len(), 3);
    let (first, second, other) = (&sent[0], &sent[1], &sent[2]);
    assert_eq!(first.id, second.id);
    assert_ne!(first.id, other.id);
    let ids = event_ids(second);
    assert_eq!(event_ids(first), ids[..1]);
    let mut distinct = ids.clone();
    distinct.sort();
    distinct.dedup();
    assert_eq!(distinct.len(), ids.len());
    assert!(event_ids(other).iter().all(|id| !ids.contains(id)));
}

#[test]
fn drops_events_without_a_random_version_4_id() {
    let shirt = product(SHIRT);
    let mut analytics = Analytics::new();
    // The state machine mints version 8 UUIDs: no such ID passes for a visit's or an event's.
    let minted = Uuid::parse_str("1b4e28ba-2fa1-81d2-883f-0016d3cca427").unwrap();
    assert_eq!(RandomId::new(minted), None);
    let none = FreshIds::default();
    let opened = ExperienceEvent {
        product_id: shirt,
        step: JourneyStep::Intro,
        fact: ExperienceFact::Journey {
            event: JourneyEvent::Opened {
                entry: JourneyEntry::default(),
            },
        },
    };
    let input = |kind| Input {
        now: MonotonicMillis(0),
        enabled: true,
        ids: none,
        kind,
    };
    assert!(
        analytics
            .handle(input(InputKind::Experience(opened)))
            .is_empty()
    );
    assert!(
        analytics
            .handle(input(InputKind::ExperimentAssigned { enabled: true }))
            .is_empty()
    );
    assert!(
        analytics
            .handle(input(InputKind::Experience(ExperienceEvent {
                product_id: shirt,
                step: JourneyStep::TryOn,
                fact: waited(WaitedWork::TryOn, WaitThreshold::Slow),
            })))
            .is_empty()
    );
    assert!(
        analytics
            .handle(input(InputKind::CartItemAdded(commerce(
                "shirt-1",
                &[("size", "M")]
            ))))
            .is_empty()
    );
}

#[test]
fn ends_a_visit_at_the_next_opening_and_drops_one_older_than_four_hours() {
    let jeans = product(2);
    let jeans_id = jeans.to_string();
    let (waist, red) = (variant_id(3), variant_id(4));
    let mut host = Host::new();
    host.open(jeans, None);
    let selection = JourneyStep::VariantSelection;
    host.journey(
        jeans,
        selection,
        JourneyEvent::StepChanged { previous: None },
    );
    host.fact(
        jeans,
        selection,
        ExperienceFact::SessionFailed {
            error: BackendError::Unavailable,
        },
    );
    host.fact(
        jeans,
        selection,
        ExperienceFact::SizesEvaluated {
            recommended: None,
            refused: Vec::new(),
            no_suitable_size: true,
        },
    );
    host.journey(
        jeans,
        selection,
        JourneyEvent::VariantChanged {
            variant_id: waist,
            foreign_ids: foreign_ids(&[("size", "32"), ("style", "l34")]),
        },
    );
    // No size: the variant has no name in events.
    host.journey(
        jeans,
        selection,
        JourneyEvent::VariantChanged {
            variant_id: red,
            foreign_ids: foreign_ids(&[("colorway", "red")]),
        },
    );
    host.input(InputKind::Hidden);
    host.journey(
        jeans,
        selection,
        JourneyEvent::PhotoSourceStarted {
            source: PhotoSource::Camera,
            origin: selection,
        },
    );
    host.wait(2);
    host.open(jeans, None);
    host.wait(14_401);
    host.close(jeans, JourneyStep::Intro);
    host.cart(&jeans_id, &[("size", "32"), ("style", "l34")]);
    // A product ID is checked only as text: 1 to 64 characters, no control character.
    host.cart("shop/item 1", &[("size", "M")]);
    host.cart("shop\titem", &[("size", "M")]);

    let mut events = vec![
        json!({ "name": "view-opened", "at": 0, "data": { "product-id": jeans_id } }),
        json!({ "name": "variant-selection-shown", "at": 0 }),
        json!({ "name": "session-failed", "at": 0, "data": { "reason": "error" } }),
        json!({ "name": "sizes-evaluated", "at": 0, "data": { "product-id": jeans_id, "refused-sizes": [], "no-suitable-size": true } }),
        json!({ "name": "variant-changed", "at": 0, "data": { "variant-id": waist.to_string(), "size": "32", "length": "l34" } }),
    ];
    let hidden = events.clone();
    events.push(json!({ "name": "photo-source-opened", "at": 0, "data": { "source": "camera" } }));
    assert_eq!(
        host.take(),
        vec![
            json!({ "visit": true, "age": 0, "events": hidden }),
            json!({ "visit": true, "age": 2, "events": events }),
            json!({ "visit": false, "events": [{ "name": "cart-item-added", "data": { "product-id": jeans_id, "size": "32", "length": "l34" } }] }),
            json!({ "visit": false, "events": [{ "name": "cart-item-added", "data": { "product-id": "shop/item 1", "size": "M" } }] }),
        ]
    );
}

#[test]
fn names_sizes_as_the_catalog_writes_them() {
    let dress = product(3);
    let dress_id = dress.to_string();
    let sizes = [
        "S = 36",
        "36/38",
        "One Size",
        "Größe 36",
        "36\u{7f}",
        "36\u{85}",
        "👗 36",
        "Size \"36\" \\ wide",
        "😀".repeat(64).as_str(),
        "36\t38",
        "",
        "x".repeat(65).as_str(),
    ]
    .map(str::to_owned);
    let variants: Vec<Variant> = sizes
        .iter()
        .zip(10..)
        .map(|(size, n)| Variant {
            id: variant_id(n),
            foreign_ids: foreign_ids(&[("size", size.as_str())]),
        })
        .collect();
    let mut host = Host::new();
    host.open(dress, Some("product-page"));
    host.fact(
        dress,
        JourneyStep::VariantSelection,
        ExperienceFact::SizesEvaluated {
            recommended: Some(variants[0].clone()),
            refused: variants[1..4].to_vec(),
            no_suitable_size: false,
        },
    );
    for each in &variants {
        host.journey(
            dress,
            JourneyStep::VariantSelection,
            JourneyEvent::VariantChanged {
                variant_id: each.id,
                foreign_ids: each.foreign_ids.clone(),
            },
        );
    }
    host.cart(&dress_id, &[("size", "36/38"), ("colorway", "black")]);
    host.close(dress, JourneyStep::VariantSelection);
    host.order(&dress_id, &[("size", "Größe 36"), ("colorway", "black")]);
    host.order("scarf-1", &[("size", "One Size")]);
    host.order("scarf-1", &[("size", "x".repeat(65).as_str())]);
    host.input(InputKind::ExperimentAssigned { enabled: false });

    let mut events = vec![
        json!({ "name": "view-opened", "at": 0, "data": { "product-id": dress_id, "entry": "product-page" } }),
        json!({ "name": "sizes-evaluated", "at": 0, "data": { "product-id": dress_id, "recommended-size": "S = 36", "refused-sizes": ["36/38", "One Size", "Größe 36"] } }),
    ];
    for (each, size) in variants.iter().zip(&sizes) {
        if analytics::shop_value(size) {
            events.push(json!({ "name": "variant-changed", "at": 0, "data": { "variant-id": each.id.to_string(), "size": size } }));
        }
    }
    assert_eq!(events.len(), 2 + 7, "seven of the sizes are sizes");
    events.push(json!({ "name": "cart-item-added", "at": 0, "data": { "product-id": dress_id, "size": "36/38" } }));
    events.push(json!({ "name": "view-closed", "at": 0, "data": { "step": "variant-selection" } }));
    let closed = events.clone();
    events.push(json!({ "name": "order-placed", "at": 0, "data": { "product-id": dress_id, "size": "Größe 36" } }));
    assert_eq!(
        host.take(),
        vec![
            json!({ "visit": true, "age": 0, "events": closed }),
            json!({ "visit": true, "age": 0, "events": events }),
            json!({ "visit": false, "events": [{ "name": "order-placed", "data": { "product-id": "scarf-1", "size": "One Size" } }] }),
            json!({ "visit": false, "events": [{ "name": "experiment-assigned", "data": { "experiment": "try-on-enabled", "variant": "disabled" } }] }),
        ]
    );
}

#[test]
fn stops_at_256_events_its_closing_included() {
    let shirt = product(SHIRT);
    let mut host = Host::new();
    host.open(shirt, None);
    for _ in 0..300 {
        host.fact(shirt, JourneyStep::Intro, ExperienceFact::ConsentGranted);
    }
    host.input(InputKind::Hidden);
    host.close(shirt, JourneyStep::Intro);
    let sent = host.take();
    let names = |message: &Value| -> Vec<String> {
        message["events"]
            .as_array()
            .unwrap()
            .iter()
            .map(|e| e["name"].as_str().unwrap().to_owned())
            .collect()
    };
    assert_eq!(names(&sent[0]).len(), MAX_EVENTS - 1);
    let last = names(&sent[1]);
    assert_eq!(last.len(), MAX_EVENTS);
    assert_eq!(last.last().map(String::as_str), Some("view-closed"));
}

#[test]
fn stops_adding_events_before_the_message_passes_60_kib_but_takes_its_closing() {
    let shirt = product(SHIRT);
    let mut host = Host::new();
    host.open(shirt, None);
    // Each evaluation names 64 sizes of 60 characters: some 4 KiB.
    let refused: Vec<Variant> = (0..64)
        .map(|n| Variant {
            id: variant_id(1000 + n),
            foreign_ids: foreign_ids(&[("size", format!("{n:0>60}").as_str())]),
        })
        .collect();
    let mut n = 0;
    loop {
        n += 1;
        host.fact(
            shirt,
            JourneyStep::VariantSelection,
            ExperienceFact::SizesEvaluated {
                recommended: None,
                refused: refused.clone(),
                no_suitable_size: false,
            },
        );
        host.input(InputKind::Hidden);
        let grew = !host.sent.is_empty();
        host.sent.clear();
        if !grew {
            break;
        }
        assert!(n < MAX_EVENTS as u32, "the bytes run out before the places");
    }
    host.close(shirt, JourneyStep::VariantSelection);
    let [closed] = &host.sent[..] else {
        panic!("one message: {:?}", host.sent)
    };
    let body = serde_json::to_vec(closed).unwrap();
    assert!(closed.events.len() > 2);
    assert!(matches!(
        closed.events.last(),
        Some(api::VisitEvent::ViewClosedEvent { .. })
    ));
    // The events before the closing fit within the cap; the closing takes the room above it.
    let before: VisitMessage = VisitMessage {
        events: closed.events[..closed.events.len() - 1].to_vec(),
        age: Some(analytics::MAX_AGE_SECONDS),
        ..closed.clone()
    };
    assert!(serde_json::to_vec(&before).unwrap().len() <= MAX_BYTES);
    assert!(body.len() <= 64 * 1024);
}

#[test]
fn sends_nothing_while_off_and_nothing_after_dispose() {
    let shirt = product(SHIRT);
    let shirt_id = shirt.to_string();
    let mut host = Host::new();
    host.open(shirt, None);
    host.fact(shirt, JourneyStep::Intro, ExperienceFact::ConsentGranted);
    // Off drops the visit.
    host.enabled = false;
    host.fact(shirt, JourneyStep::Intro, ExperienceFact::ConsentGranted);
    host.input(InputKind::EntrypointShown {
        product_id: shirt_id.clone(),
        entry: "product-page".into(),
    });
    host.cart(&shirt_id, &[("size", "M")]);
    host.fact(
        shirt,
        JourneyStep::PhotoUpload,
        waited(WaitedWork::Photo, WaitThreshold::Slow),
    );
    host.enabled = true;
    host.close(shirt, JourneyStep::Intro);
    host.input(InputKind::Hidden);
    assert_eq!(host.take(), Vec::<Value>::new());

    host.open(shirt, None);
    host.fact(shirt, JourneyStep::Intro, ExperienceFact::ConsentGranted);
    host.input(InputKind::Dispose);
    host.close(shirt, JourneyStep::Intro);
    host.cart(&shirt_id, &[("size", "M")]);
    host.input(InputKind::ExperimentAssigned { enabled: true });
    host.fact(
        shirt,
        JourneyStep::TryOn,
        waited(WaitedWork::TryOn, WaitThreshold::Deadline),
    );
    let sent = host.take();
    assert_eq!(
        sent.len(),
        1,
        "the visit goes out at dispose, nothing after: {sent:?}"
    );
    assert_eq!(sent[0]["events"].as_array().unwrap().len(), 2);
}

/// A result from before, restored or answered from earlier try-ons, is
/// shown in an opening that never named its variant: the presented fact
/// names it itself. Without the variant's foreign IDs, nothing is recorded.
#[test]
fn names_a_presented_result_from_the_fact_itself() {
    let shirt = product(SHIRT);
    let shirt_id = shirt.to_string();
    let medium = variant_id(2);
    let small = variant_id(3);
    let presented = |variant_id, foreign_ids| JourneyEvent::ImagePresented {
        result: PresentedResult {
            try_on_id: TryOnId(uuid(4)),
            variant_id,
        },
        foreign_ids,
    };
    let mut host = Host::new();
    host.open(shirt, None);
    host.journey(
        shirt,
        JourneyStep::TryOn,
        presented(medium, Some(foreign_ids(&[("size", "M")]))),
    );
    host.journey(shirt, JourneyStep::TryOn, presented(small, None));
    // The presented variant is named for later facts too.
    host.fact(
        shirt,
        JourneyStep::TryOn,
        ExperienceFact::TryOnFailed {
            request_id: request(1),
            variant_id: medium,
            failure: TryOnRequestFailure::Backend {
                error: BackendError::Internal,
            },
            timed_out: false,
        },
    );
    host.close(shirt, JourneyStep::TryOn);
    let m = json!({ "variant-id": medium.to_string(), "size": "M" });
    assert_eq!(
        host.take(),
        vec![json!({ "visit": true, "age": 0, "events": [
            { "name": "view-opened", "at": 0, "data": { "product-id": shirt_id } },
            { "name": "try-on-result-shown", "at": 0, "data": m },
            { "name": "try-on-failed", "at": 0, "data": { "variant-id": medium.to_string(), "size": "M", "reason": "error" } },
            { "name": "view-closed", "at": 0, "data": { "step": "try-on" } },
        ] })]
    );
}

/// A requested try-on whose outcome became unknown is a failed try-on with
/// an unknown outcome. It can still end later, so the visit holds that end
/// too. A background try-on's unknown outcome records nothing.
#[test]
fn records_an_uncertain_requested_try_on_as_failed_with_an_unknown_outcome() {
    let shirt = product(SHIRT);
    let medium = variant_id(2);
    let mut host = Host::new();
    host.open(shirt, None);
    host.journey(
        shirt,
        JourneyStep::VariantSelection,
        JourneyEvent::VariantChanged {
            variant_id: medium,
            foreign_ids: foreign_ids(&[("size", "M")]),
        },
    );
    host.fact(
        shirt,
        JourneyStep::TryOn,
        ExperienceFact::TryOnUncertain {
            variant_id: medium,
            timed_out: false,
        },
    );
    host.fact(
        shirt,
        JourneyStep::TryOn,
        ExperienceFact::OperationUncertain {
            work: UncertainWork::BackgroundTryOn,
            timed_out: false,
        },
    );
    // A variant no fact of the opening named: nothing to name it by.
    host.fact(
        shirt,
        JourneyStep::TryOn,
        ExperienceFact::TryOnUncertain {
            variant_id: variant_id(3),
            timed_out: false,
        },
    );
    host.journey(
        shirt,
        JourneyStep::TryOn,
        JourneyEvent::ImagePresented {
            result: PresentedResult {
                try_on_id: TryOnId(uuid(4)),
                variant_id: medium,
            },
            foreign_ids: None,
        },
    );
    host.close(shirt, JourneyStep::TryOn);
    let m = json!({ "variant-id": medium.to_string(), "size": "M" });
    assert_eq!(
        host.take(),
        vec![json!({ "visit": true, "age": 0, "events": [
            { "name": "view-opened", "at": 0, "data": { "product-id": shirt.to_string() } },
            { "name": "variant-changed", "at": 0, "data": m },
            { "name": "try-on-failed", "at": 0, "data": { "variant-id": medium.to_string(), "size": "M", "reason": "unknown-outcome" } },
            { "name": "try-on-result-shown", "at": 0, "data": m },
            { "name": "view-closed", "at": 0, "data": { "step": "try-on" } },
        ] })]
    );
}

/// Work whose deadline passed fails as a timeout, whatever its abort made of
/// it: an unknown outcome or a failure, for a photo, a height or a try-on.
#[test]
fn records_work_past_its_deadline_as_a_timeout() {
    let shirt = product(SHIRT);
    let medium = variant_id(2);
    let mut host = Host::new();
    host.open(shirt, None);
    host.journey(
        shirt,
        JourneyStep::VariantSelection,
        JourneyEvent::VariantChanged {
            variant_id: medium,
            foreign_ids: foreign_ids(&[("size", "M")]),
        },
    );
    let late = [
        ExperienceFact::Photo {
            event: PhotoEvent::Failed {
                operation: operation(),
                photo: photo(PhotoSource::Camera),
                error: BackendError::Unavailable,
            },
            timed_out: true,
        },
        ExperienceFact::OperationUncertain {
            work: UncertainWork::Photo,
            timed_out: true,
        },
        ExperienceFact::OperationUncertain {
            work: UncertainWork::Height,
            timed_out: true,
        },
        ExperienceFact::Height {
            event: BodyEvent::SetHeightFailed {
                operation: operation(),
                height: HeightCm(180.0),
                error: BackendError::Unavailable,
            },
            timed_out: true,
        },
        ExperienceFact::TryOnUncertain {
            variant_id: medium,
            timed_out: true,
        },
        ExperienceFact::TryOnFailed {
            request_id: request(1),
            variant_id: medium,
            failure: TryOnRequestFailure::Backend {
                error: BackendError::Unavailable,
            },
            timed_out: true,
        },
    ];
    for fact in late {
        host.fact(shirt, JourneyStep::TryOn, fact);
    }
    host.close(shirt, JourneyStep::TryOn);
    let m = json!({ "variant-id": medium.to_string(), "size": "M" });
    let timeout = json!({ "variant-id": medium.to_string(), "size": "M", "reason": "timeout" });
    assert_eq!(
        host.take(),
        vec![json!({ "visit": true, "age": 0, "events": [
            { "name": "view-opened", "at": 0, "data": { "product-id": shirt.to_string() } },
            { "name": "variant-changed", "at": 0, "data": m },
            { "name": "photo-failed", "at": 0, "data": { "reason": "timeout" } },
            { "name": "photo-failed", "at": 0, "data": { "reason": "timeout" } },
            { "name": "height-failed", "at": 0, "data": { "reason": "timeout" } },
            { "name": "height-failed", "at": 0, "data": { "reason": "timeout" } },
            { "name": "try-on-failed", "at": 0, "data": timeout },
            { "name": "try-on-failed", "at": 0, "data": timeout },
            { "name": "view-closed", "at": 0, "data": { "step": "try-on" } },
        ] })]
    );
}

/// Off is one rule: whatever comes in while the shop has analytics off drops
/// the visit, and nothing goes out; a visit recorded before is not sent
/// when analytics is on again.
#[test]
fn drops_the_visit_on_any_input_while_off() {
    let shirt = product(SHIRT);
    let shirt_id = shirt.to_string();
    let off: [fn(&mut Host); 6] = [
        |host| host.open(product(SHIRT), None),
        |host| host.input(InputKind::Hidden),
        |host| host.cart(&product(SHIRT).to_string(), &[("size", "M")]),
        |host| host.order("trousers-1", &[("size", "32")]),
        |host| host.input(InputKind::ExperimentAssigned { enabled: true }),
        |host| {
            host.fact(
                product(SHIRT),
                JourneyStep::PhotoUpload,
                waited(WaitedWork::Photo, WaitThreshold::Deadline),
            );
        },
    ];
    for input in off {
        let mut host = Host::new();
        host.open(shirt, None);
        host.fact(shirt, JourneyStep::Intro, ExperienceFact::ConsentGranted);
        host.enabled = false;
        input(&mut host);
        host.enabled = true;
        host.input(InputKind::Hidden);
        host.close(shirt, JourneyStep::Intro);
        host.cart(&shirt_id, &[("size", "M")]);
        assert_eq!(
            host.take(),
            vec![
                json!({ "visit": false, "events": [{ "name": "cart-item-added", "data": { "product-id": shirt_id, "size": "M" } }] })
            ]
        );
    }

    // Disposed while off: the visit is dropped, and nothing goes out after.
    let mut host = Host::new();
    host.open(shirt, None);
    host.enabled = false;
    host.input(InputKind::Dispose);
    host.enabled = true;
    host.input(InputKind::ExperimentAssigned { enabled: true });
    host.open(shirt, None);
    host.close(shirt, JourneyStep::Intro);
    assert_eq!(host.take(), Vec::<Value>::new());
}

/// The product ID and the entry point's label are checked only as text: any
/// 1 to 64 characters without a control character.
#[test]
fn sends_an_entry_point_by_the_shops_own_text() {
    let mut host = Host::new();
    host.input(InputKind::EntrypointShown {
        product_id: "shop/item 1".into(),
        entry: "product page".into(),
    });
    host.input(InputKind::EntrypointShown {
        product_id: "shirt-1".into(),
        entry: "product\npage".into(),
    });
    host.input(InputKind::EntrypointShown {
        product_id: String::new(),
        entry: "product-page".into(),
    });
    assert_eq!(
        host.take(),
        vec![
            json!({ "visit": false, "events": [{ "name": "entrypoint-shown", "data": { "product-id": "shop/item 1", "entry": "product page" } }] })
        ]
    );
}
