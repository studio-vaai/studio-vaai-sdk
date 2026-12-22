//! The try-on's analytics: the experience's facts as the visits and events
//! the collector takes (`POST /events`). See the [README](../README.md).
//!
//! [`Analytics`] is a reducer. It performs no I/O, reads no clock and draws
//! no randomness: each [`Input`] brings the time on the host's monotonic
//! clock, whether the shop has analytics on, and fresh random IDs, and
//! [`Analytics::handle`] returns the messages to send.

use std::collections::BTreeMap;

use api::{
    AnalyticsFailureReason, AnalyticsOperationTiming, AnalyticsOperationTimingThreshold,
    AnalyticsOperationTimingWork, AnalyticsPhotoSource, AnalyticsProductSize, AnalyticsVariant,
    AnalyticsViewStep, CartItemAddRequestedEvent, CartItemAddedEvent, ConsentGrantedEvent,
    EntrypointShownEvent, EntrypointShownEventData, ExperimentAssignedEvent,
    ExperimentAssignedEventData, ExperimentAssignedEventDataVariant, HeightFailedEvent,
    HeightFailedEventData, HeightSetEvent, HeightStepShownEvent, IntroShownEvent,
    OperationTimingEvent, OrderPlacedEvent, PhotoAcceptedEvent, PhotoAcceptedEventData,
    PhotoFailedEvent, PhotoFailedEventData, PhotoRejectedEvent, PhotoRejectedEventData,
    PhotoSourceCancelledEvent, PhotoSourceCancelledEventData, PhotoSourceFailedEvent,
    PhotoSourceFailedEventData, PhotoSourceOpenedEvent, PhotoSourceOpenedEventData,
    PhotoSubmittedEvent, PhotoSubmittedEventData, SessionFailedEvent, SessionFailedEventData,
    SizesEvaluatedEvent, SizesEvaluatedEventData, TryOnFailedEvent, TryOnFailedEventData,
    TryOnRefusedEvent, TryOnRefusedEventData, TryOnResultShownEvent, TryOnStartedEvent,
    TryOnStartedEventData, TryOnStartedEventDataOrigin, VariantChangedEvent,
    VariantSelectionShownEvent, ViewClosedEvent, ViewClosedEventData, ViewOpenedEvent,
    ViewOpenedEventData, VisitEvent, VisitMessage,
};
use state_machine::runtime::experience_events::{ExperienceEvent, ExperienceFact};
use state_machine::{
    AxisKey, BodyEvent, DeviceRecoveryEvent, ForeignIds, JourneyEvent, JourneyStep,
    MonotonicMillis, PhotoEvent, PhotoSource, ProductId, TryOnRequestOrigin, UncertainWork,
    VariantId, WaitThreshold, WaitedWork,
};
use uuid::Uuid;

// ---------------------------------------------------------------------------
// Values
// ---------------------------------------------------------------------------

/// The most events a visit holds: the collector refuses more.
pub const MAX_EVENTS: usize = 256;
/// The oldest a visit gets, in seconds: the collector refuses an older one,
/// so it is dropped.
pub const MAX_AGE_SECONDS: i32 = 4 * 60 * 60;
/// The most bytes a visit's message takes. A visit leaves the page in a
/// `keepalive` request, which browsers cap at 64 KiB; the room above this,
/// up to the collector's 64 KiB, stays for the visit's closing.
pub const MAX_BYTES: usize = 60 * 1024;
/// The longest value the shop writes itself, in characters (code points).
const MAX_SHOP_VALUE_CHARS: usize = 64;

/// A random identifier the host drew: a UUID version 4, made for this visit
/// or event alone. It never derives from anything the session holds; the
/// state machine's own identifiers are version 8, so none passes for one.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub struct RandomId(Uuid);

impl RandomId {
    /// The identifier, if it is a UUID version 4.
    pub fn new(uuid: Uuid) -> Option<Self> {
        (uuid.get_version_num() == 4).then_some(Self(uuid))
    }

    /// The identifier, if the text is a UUID version 4.
    pub fn parse(text: &str) -> Option<Self> {
        Uuid::try_parse(text).ok().and_then(Self::new)
    }
}

/// The fresh random identifiers the host draws for one input: one for a
/// visit that the input may open, one for an event it may record. Either is
/// absent when the host has no random source; what needs it is then dropped.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct FreshIds {
    pub visit: Option<RandomId>,
    pub event: Option<RandomId>,
}

/// A cart item or an order: its product by the product's ID as the APIs name
/// it, the same as `view-opened`'s, and the variant's item on each axis. The
/// shop's cart does not know the variant ID.
#[derive(Clone, Debug, Default, PartialEq, Eq)]
pub struct CommerceItem {
    pub product_id: String,
    pub foreign_ids: BTreeMap<String, String>,
}

// ---------------------------------------------------------------------------
// Protocol
// ---------------------------------------------------------------------------

/// One input, with what the host knows at that moment.
#[derive(Clone, Debug, PartialEq)]
pub struct Input {
    /// Now, on the host's monotonic clock.
    pub now: MonotonicMillis,
    /// Whether the shop has analytics on. Off drops the visit, whatever the
    /// input, and sends nothing.
    pub enabled: bool,
    pub ids: FreshIds,
    pub kind: InputKind,
}

#[derive(Clone, Debug, PartialEq)]
pub enum InputKind {
    /// A fact of the experience, as the state machine reports it.
    Experience(ExperienceEvent),
    /// The shop's cart confirmed an item. It joins the visit of its product
    /// while the visit can take it, and goes alone otherwise.
    CartItemAdded(CommerceItem),
    /// The shop confirmed an order, one per ordered variant. It joins a
    /// visit as a cart item does.
    OrderPlaced(CommerceItem),
    /// The shop showed the try-on's entry point. Always alone.
    EntrypointShown { product_id: String, entry: String },
    /// The shop put the shopper into an arm of the try-on experiment.
    /// Always alone.
    ExperimentAssigned { enabled: bool },
    /// The page was hidden or the app went to the background: the last
    /// moment it surely runs, so the visit goes out if it grew.
    Hidden,
    /// The analytics goes away: the visit goes out if it grew, and nothing
    /// is recorded after.
    Dispose,
}

// ---------------------------------------------------------------------------
// State
// ---------------------------------------------------------------------------

/// The visits of one analytics object, one at a time, in memory only.
#[derive(Clone, Debug, Default, PartialEq)]
pub struct Analytics {
    state: State,
}

#[derive(Clone, Debug, Default, PartialEq)]
enum State {
    /// No visit: none opened yet, or the last one was dropped.
    #[default]
    NoVisit,
    /// The try-on is open, and the visit records its events.
    Open(Visit),
    /// The try-on closed. Late events still join, and each goes out at once.
    Closed(Visit),
    /// Disposed: nothing is recorded or sent anymore.
    Disposed,
}

/// The events of one opening of the try-on.
#[derive(Clone, Debug, PartialEq)]
struct Visit {
    id: RandomId,
    product_id: ProductId,
    /// When the try-on opened.
    opened: MonotonicMillis,
    /// Every event so far, each as it is sent, in the order they happened.
    events: Vec<VisitEvent>,
    /// The bytes the events take in the message, each with one comma.
    bytes: usize,
    /// How many events the last message held.
    sent: usize,
    /// An event did not fit: the visit takes no more, except its closing.
    full: bool,
    /// The variants named so far, as events name them.
    variants: BTreeMap<VariantId, AnalyticsVariant>,
}

// ---------------------------------------------------------------------------
// Additions and functions
// ---------------------------------------------------------------------------

/// Whether a value an event holds as text, such as a product ID or what the
/// shop writes itself, an entry point's label, a size or a length ("product
/// page", "36/38", "Größe 36"), is one the collector takes: 1 to 64
/// characters, none a control character.
pub fn shop_value(value: &str) -> bool {
    let count = value.chars().count();
    (1..=MAX_SHOP_VALUE_CHARS).contains(&count) && !value.chars().any(char::is_control)
}

/// A variant's size, its item on the `size` axis, and its length where it
/// has one. Our catalog sells lengths along the `style` axis (W27 L30).
fn sized<'a>(item: impl Fn(&str) -> Option<&'a str>) -> Option<(String, Option<String>)> {
    let size = item("size").filter(|size| shop_value(size))?;
    let length = item("length")
        .or_else(|| item("style"))
        .filter(|length| shop_value(length));
    Some((size.to_owned(), length.map(str::to_owned)))
}

fn axis<'a>(foreign_ids: &'a ForeignIds) -> impl Fn(&str) -> Option<&'a str> {
    move |name: &str| {
        foreign_ids
            .get(&AxisKey::from(name))
            .map(|item| item.0.as_str())
    }
}

/// A variant as the try-on's events name it: its ID with its size and length.
fn variant(id: VariantId, foreign_ids: &ForeignIds) -> Option<AnalyticsVariant> {
    let (size, length) = sized(axis(foreign_ids))?;
    Some(AnalyticsVariant {
        variant_id: id.to_string(),
        size,
        length,
    })
}

/// A cart item or order: its product with the variant's size and length.
fn product_size(item: &CommerceItem) -> Option<AnalyticsProductSize> {
    if !shop_value(&item.product_id) {
        return None;
    }
    let (size, length) = sized(|name| item.foreign_ids.get(name).map(String::as_str))?;
    Some(AnalyticsProductSize {
        product_id: item.product_id.clone(),
        size,
        length,
    })
}

/// The bytes a value takes as JSON, as it is sent.
fn json_len(value: &impl serde::Serialize) -> usize {
    serde_json::to_vec(value).map_or(usize::MAX, |json| json.len())
}

fn is_closing(event: &VisitEvent) -> bool {
    matches!(event, VisitEvent::ViewClosedEvent { .. })
}

fn view_step(step: JourneyStep) -> AnalyticsViewStep {
    match step {
        JourneyStep::Intro => AnalyticsViewStep::Intro,
        JourneyStep::Camera | JourneyStep::PhotoUpload | JourneyStep::PhotoRejected => {
            AnalyticsViewStep::Photo
        }
        JourneyStep::Height => AnalyticsViewStep::Height,
        JourneyStep::VariantSelection => AnalyticsViewStep::VariantSelection,
        JourneyStep::TryOn => AnalyticsViewStep::TryOn,
    }
}

fn photo_source(source: PhotoSource) -> AnalyticsPhotoSource {
    match source {
        PhotoSource::Camera => AnalyticsPhotoSource::Camera,
        PhotoSource::Library => AnalyticsPhotoSource::Library,
    }
}

impl Visit {
    /// Whole seconds since the try-on opened; past four hours, one more
    /// than four hours.
    fn seconds(&self, now: MonotonicMillis) -> i32 {
        let seconds = now.0.saturating_sub(self.opened.0) / 1000;
        i32::try_from(seconds)
            .unwrap_or(i32::MAX)
            .min(MAX_AGE_SECONDS + 1)
    }

    /// The bytes of the visit's message whose events take `events_bytes`
    /// (each with one comma), at the largest age it can be sent with: so the
    /// count holds for every message of the visit.
    fn message_len(&self, events_bytes: usize) -> usize {
        let envelope = json_len(&VisitMessage {
            id: Some(self.id.0.to_string()),
            age: Some(MAX_AGE_SECONDS),
            events: Vec::new(),
        });
        // One comma less than events: none after the last.
        envelope.saturating_add(events_bytes.saturating_sub(1))
    }

    /// Remembers the variant a fact names with its foreign IDs, so later
    /// facts about the same variant can name it.
    fn remember(&mut self, fact: &ExperienceFact) {
        let (id, foreign_ids) = match fact {
            ExperienceFact::TryOnRequested {
                variant_id,
                foreign_ids,
                ..
            } => (*variant_id, foreign_ids),
            ExperienceFact::Journey {
                event:
                    JourneyEvent::VariantChanged {
                        variant_id,
                        foreign_ids,
                    },
            } => (*variant_id, foreign_ids),
            ExperienceFact::AddToCartRequested { request } => {
                (request.variant_id, &request.foreign_ids)
            }
            ExperienceFact::Journey {
                event:
                    JourneyEvent::ImagePresented {
                        result,
                        foreign_ids: Some(foreign_ids),
                    },
            } => (result.variant_id, foreign_ids),
            _ => return,
        };
        if let Some(named) = variant(id, foreign_ids) {
            self.variants.insert(id, named);
        }
    }

    /// The variant as events name it, once a fact named it with its size.
    fn named(&self, id: VariantId) -> Option<AnalyticsVariant> {
        self.variants.get(&id).cloned()
    }

    /// One fact as the event the visit records, with its ID and time; or
    /// none, for facts a visit does not record. Every fact is decided here.
    fn event(&self, event: &ExperienceEvent, id: RandomId, at: i32) -> Option<VisitEvent> {
        let id = id.0.to_string();
        let at = Some(at);
        let step = event.step;
        Some(match &event.fact {
            ExperienceFact::Journey { event } => match event {
                // The opening starts the visit; it never reaches this.
                JourneyEvent::Opened { .. } => return None,
                JourneyEvent::Closed { .. } => VisitEvent::ViewClosedEvent {
                    event: ViewClosedEvent {
                        id,
                        at,
                        data: ViewClosedEventData {
                            step: view_step(step),
                        },
                    },
                },
                JourneyEvent::StepChanged { .. } => match step {
                    JourneyStep::Intro => VisitEvent::IntroShownEvent {
                        event: IntroShownEvent { id, at },
                    },
                    JourneyStep::Height => VisitEvent::HeightStepShownEvent {
                        event: HeightStepShownEvent { id, at },
                    },
                    JourneyStep::VariantSelection => VisitEvent::VariantSelectionShownEvent {
                        event: VariantSelectionShownEvent { id, at },
                    },
                    JourneyStep::Camera
                    | JourneyStep::PhotoUpload
                    | JourneyStep::PhotoRejected
                    | JourneyStep::TryOn => return None,
                },
                JourneyEvent::PhotoSourceStarted { source, .. } => {
                    VisitEvent::PhotoSourceOpenedEvent {
                        event: PhotoSourceOpenedEvent {
                            id,
                            at,
                            data: PhotoSourceOpenedEventData {
                                source: photo_source(*source),
                            },
                        },
                    }
                }
                JourneyEvent::PhotoSourceCancelled { source, .. } => {
                    VisitEvent::PhotoSourceCancelledEvent {
                        event: PhotoSourceCancelledEvent {
                            id,
                            at,
                            data: PhotoSourceCancelledEventData {
                                source: photo_source(*source),
                            },
                        },
                    }
                }
                // The photo goes to our check; sent again for each attempt.
                JourneyEvent::PhotoProcessing { source } => VisitEvent::PhotoSubmittedEvent {
                    event: PhotoSubmittedEvent {
                        id,
                        at,
                        data: PhotoSubmittedEventData {
                            source: photo_source(*source),
                        },
                    },
                },
                JourneyEvent::VariantChanged { variant_id, .. } => {
                    VisitEvent::VariantChangedEvent {
                        event: VariantChangedEvent {
                            id,
                            at,
                            data: self.named(*variant_id)?,
                        },
                    }
                }
                JourneyEvent::ImagePresented { result, .. } => VisitEvent::TryOnResultShownEvent {
                    event: TryOnResultShownEvent {
                        id,
                        at,
                        data: self.named(result.variant_id)?,
                    },
                },
            },
            ExperienceFact::ConsentGranted => VisitEvent::ConsentGrantedEvent {
                event: ConsentGrantedEvent { id, at },
            },
            ExperienceFact::SessionFailed { .. } => VisitEvent::SessionFailedEvent {
                event: SessionFailedEvent {
                    id,
                    at,
                    data: SessionFailedEventData {
                        reason: AnalyticsFailureReason::Error,
                    },
                },
            },
            ExperienceFact::Photo { event, timed_out } => match event {
                PhotoEvent::Committed { photo, .. } => VisitEvent::PhotoAcceptedEvent {
                    event: PhotoAcceptedEvent {
                        id,
                        at,
                        data: Some(PhotoAcceptedEventData {
                            source: Some(photo_source(photo.source)),
                        }),
                    },
                },
                PhotoEvent::Rejected { photo, .. } => VisitEvent::PhotoRejectedEvent {
                    event: PhotoRejectedEvent {
                        id,
                        at,
                        data: Some(PhotoRejectedEventData {
                            source: Some(photo_source(photo.source)),
                        }),
                    },
                },
                PhotoEvent::Failed { .. } => {
                    photo_failed(id, at, reason(*timed_out, AnalyticsFailureReason::Error))
                }
            },
            ExperienceFact::Height { event, timed_out } => match event {
                BodyEvent::HeightSet { .. } => VisitEvent::HeightSetEvent {
                    event: HeightSetEvent { id, at },
                },
                BodyEvent::SetHeightFailed { .. } => {
                    height_failed(id, at, reason(*timed_out, AnalyticsFailureReason::Error))
                }
            },
            ExperienceFact::OperationUncertain { work, timed_out } => match work {
                UncertainWork::Photo => photo_failed(
                    id,
                    at,
                    reason(*timed_out, AnalyticsFailureReason::UnknownOutcome),
                ),
                UncertainWork::Height => height_failed(
                    id,
                    at,
                    reason(*timed_out, AnalyticsFailureReason::UnknownOutcome),
                ),
                // A requested try-on's is `TryOnUncertain`, which names its
                // variant; a background try-on is no shopper's.
                UncertainWork::RequestedTryOn
                | UncertainWork::BackgroundTryOn
                | UncertainWork::Other => return None,
            },
            ExperienceFact::DeviceRecovery { event } => {
                let source = match event {
                    DeviceRecoveryEvent::PickerCancelled => return None,
                    DeviceRecoveryEvent::PickerFailed { .. } => AnalyticsPhotoSource::Library,
                    DeviceRecoveryEvent::CameraAcquireFailed { .. }
                    | DeviceRecoveryEvent::CameraLost { .. }
                    | DeviceRecoveryEvent::CaptureFailed { .. } => AnalyticsPhotoSource::Camera,
                };
                VisitEvent::PhotoSourceFailedEvent {
                    event: PhotoSourceFailedEvent {
                        id,
                        at,
                        data: PhotoSourceFailedEventData {
                            source,
                            reason: AnalyticsFailureReason::Error,
                        },
                    },
                }
            }
            // The request names the variant for later facts; the start, the
            // refusal or the failure is what a visit records.
            ExperienceFact::TryOnRequested { .. } => return None,
            // Sent alone, never in the visit: `experience` sends it.
            ExperienceFact::OperationWaited { .. } => return None,
            // Only a new try-on: none for a request answered from earlier
            // try-ons.
            ExperienceFact::TryOnStarted {
                variant_id, origin, ..
            } => {
                let AnalyticsVariant {
                    variant_id,
                    size,
                    length,
                } = self.named(*variant_id)?;
                let origin = match origin {
                    TryOnRequestOrigin::Shopper => TryOnStartedEventDataOrigin::Shopper,
                    TryOnRequestOrigin::Automatic => TryOnStartedEventDataOrigin::Automatic,
                };
                VisitEvent::TryOnStartedEvent {
                    event: TryOnStartedEvent {
                        id,
                        at,
                        data: TryOnStartedEventData {
                            variant_id,
                            size,
                            length,
                            origin: Some(origin),
                        },
                    },
                }
            }
            ExperienceFact::TryOnResolved { .. }
            | ExperienceFact::TryOnRendered { .. }
            | ExperienceFact::TryOnDetached { .. } => return None,
            ExperienceFact::TryOnRefused { variant_id, .. } => {
                let AnalyticsVariant {
                    variant_id,
                    size,
                    length,
                } = self.named(*variant_id)?;
                VisitEvent::TryOnRefusedEvent {
                    event: TryOnRefusedEvent {
                        id,
                        at,
                        data: TryOnRefusedEventData {
                            variant_id,
                            size,
                            length,
                        },
                    },
                }
            }
            ExperienceFact::TryOnFailed {
                variant_id,
                timed_out,
                ..
            } => {
                let AnalyticsVariant {
                    variant_id,
                    size,
                    length,
                } = self.named(*variant_id)?;
                VisitEvent::TryOnFailedEvent {
                    event: TryOnFailedEvent {
                        id,
                        at,
                        data: TryOnFailedEventData {
                            variant_id,
                            size,
                            length,
                            reason: reason(*timed_out, AnalyticsFailureReason::Error),
                        },
                    },
                }
            }
            // Its outcome is unknown; it can still end as shown or failed.
            ExperienceFact::TryOnUncertain {
                variant_id,
                timed_out,
            } => {
                let AnalyticsVariant {
                    variant_id,
                    size,
                    length,
                } = self.named(*variant_id)?;
                VisitEvent::TryOnFailedEvent {
                    event: TryOnFailedEvent {
                        id,
                        at,
                        data: TryOnFailedEventData {
                            variant_id,
                            size,
                            length,
                            reason: reason(*timed_out, AnalyticsFailureReason::UnknownOutcome),
                        },
                    },
                }
            }
            ExperienceFact::AddToCartRequested { request } => {
                VisitEvent::CartItemAddRequestedEvent {
                    event: CartItemAddRequestedEvent {
                        id,
                        at,
                        data: self.named(request.variant_id)?,
                    },
                }
            }
            ExperienceFact::SizesEvaluated {
                recommended,
                refused,
                no_suitable_size,
            } => {
                let size =
                    |foreign_ids: &ForeignIds| sized(axis(foreign_ids)).map(|(size, _)| size);
                let mut refused_sizes: Vec<String> = Vec::new();
                for each in refused {
                    if let Some(size) = size(&each.foreign_ids)
                        && !refused_sizes.contains(&size)
                    {
                        refused_sizes.push(size);
                    }
                }
                VisitEvent::SizesEvaluatedEvent {
                    event: SizesEvaluatedEvent {
                        id,
                        at,
                        data: SizesEvaluatedEventData {
                            // The product `view-opened` named: the visit's own.
                            product_id: self.product_id.to_string(),
                            recommended_size: recommended
                                .as_ref()
                                .and_then(|each| size(&each.foreign_ids)),
                            refused_sizes,
                            no_suitable_size: no_suitable_size.then_some(true),
                        },
                    },
                }
            }
        })
    }
}

/// Why work failed or became unknown: a timeout once its deadline passed,
/// whatever the abort made of it; otherwise `otherwise`.
fn reason(timed_out: bool, otherwise: AnalyticsFailureReason) -> AnalyticsFailureReason {
    if timed_out {
        AnalyticsFailureReason::Timeout
    } else {
        otherwise
    }
}

/// The standalone event for a wait past one of its thresholds.
fn operation_timing(id: RandomId, work: WaitedWork, threshold: WaitThreshold) -> VisitEvent {
    VisitEvent::OperationTimingEvent {
        event: OperationTimingEvent {
            id: id.0.to_string(),
            data: AnalyticsOperationTiming {
                work: match work {
                    WaitedWork::Photo => AnalyticsOperationTimingWork::Photo,
                    WaitedWork::TryOn => AnalyticsOperationTimingWork::TryOn,
                },
                threshold: match threshold {
                    WaitThreshold::Slow => AnalyticsOperationTimingThreshold::Slow,
                    WaitThreshold::Deadline => AnalyticsOperationTimingThreshold::Deadline,
                },
            },
        },
    }
}

fn photo_failed(id: String, at: Option<i32>, reason: AnalyticsFailureReason) -> VisitEvent {
    VisitEvent::PhotoFailedEvent {
        event: PhotoFailedEvent {
            id,
            at,
            data: PhotoFailedEventData { reason },
        },
    }
}

fn height_failed(id: String, at: Option<i32>, reason: AnalyticsFailureReason) -> VisitEvent {
    VisitEvent::HeightFailedEvent {
        event: HeightFailedEvent {
            id,
            at,
            data: HeightFailedEventData { reason },
        },
    }
}

/// Why an event did not join the visit.
enum Refused {
    /// The visit is full.
    NoRoom,
    /// The visit is older than four hours: it is dropped.
    Expired,
}

// ---------------------------------------------------------------------------
// What each input does
// ---------------------------------------------------------------------------

impl Analytics {
    pub fn new() -> Self {
        Self::default()
    }

    /// Takes one input; returns the messages to send, in order.
    pub fn handle(&mut self, input: Input) -> Vec<VisitMessage> {
        let Input {
            now,
            enabled,
            ids,
            kind,
        } = input;
        let mut out = Vec::new();
        if matches!(self.state, State::Disposed) {
            return out;
        }
        // Off is one rule: the visit is dropped and nothing goes out.
        if !enabled {
            self.state = match kind {
                InputKind::Dispose => State::Disposed,
                _ => State::NoVisit,
            };
            return out;
        }
        match kind {
            InputKind::Experience(event) => self.experience(event, now, ids, &mut out),
            InputKind::CartItemAdded(item) => {
                self.commerce(&item, now, ids, &mut out, |id, at, data| {
                    VisitEvent::CartItemAddedEvent {
                        event: CartItemAddedEvent { id, at, data },
                    }
                });
            }
            InputKind::OrderPlaced(item) => {
                self.commerce(&item, now, ids, &mut out, |id, at, data| {
                    VisitEvent::OrderPlacedEvent {
                        event: OrderPlacedEvent { id, at, data },
                    }
                });
            }
            InputKind::EntrypointShown { product_id, entry } => {
                if let Some(id) = ids.event
                    && shop_value(&product_id)
                    && shop_value(&entry)
                {
                    out.push(alone(VisitEvent::EntrypointShownEvent {
                        event: EntrypointShownEvent {
                            id: id.0.to_string(),
                            data: EntrypointShownEventData { product_id, entry },
                        },
                    }));
                }
            }
            InputKind::ExperimentAssigned { enabled: arm } => {
                if let Some(id) = ids.event {
                    let variant = if arm {
                        ExperimentAssignedEventDataVariant::Enabled
                    } else {
                        ExperimentAssignedEventDataVariant::Disabled
                    };
                    out.push(alone(VisitEvent::ExperimentAssignedEvent {
                        event: ExperimentAssignedEvent {
                            id: id.0.to_string(),
                            data: ExperimentAssignedEventData { variant },
                        },
                    }));
                }
            }
            InputKind::Hidden => self.send_visit(now, &mut out),
            InputKind::Dispose => {
                self.send_visit(now, &mut out);
                self.state = State::Disposed;
            }
        }
        out
    }

    fn visit_mut(&mut self) -> Option<&mut Visit> {
        match &mut self.state {
            State::Open(visit) | State::Closed(visit) => Some(visit),
            State::NoVisit | State::Disposed => None,
        }
    }

    fn experience(
        &mut self,
        event: ExperienceEvent,
        now: MonotonicMillis,
        ids: FreshIds,
        out: &mut Vec<VisitMessage>,
    ) {
        if let ExperienceFact::Journey {
            event: JourneyEvent::Opened { entry },
        } = &event.fact
        {
            self.open(event.product_id, entry.entry.as_deref(), now, ids, out);
            return;
        }
        // Always alone, once, whether or not a visit is open: the visit
        // repeats its events in every message, so a count at intake would
        // count it again.
        if let ExperienceFact::OperationWaited { work, threshold } = event.fact {
            if let Some(id) = ids.event {
                out.push(alone(operation_timing(id, work, threshold)));
            }
            return;
        }
        let Some(visit) = self.visit_mut() else {
            return;
        };
        visit.remember(&event.fact);
        let at = visit.seconds(now);
        let recorded = ids.event.and_then(|id| visit.event(&event, id, at));
        if matches!(
            event.fact,
            ExperienceFact::Journey {
                event: JourneyEvent::Closed { .. }
            }
        ) {
            self.state = match std::mem::take(&mut self.state) {
                State::Open(visit) => State::Closed(visit),
                other => other,
            };
        }
        match recorded {
            Some(recorded) => {
                self.record(recorded, now, out);
            }
            // A full visit still goes out when the try-on closes.
            None if matches!(self.state, State::Closed(_)) => self.send_visit(now, out),
            None => {}
        }
    }

    /// The try-on opens: the previous visit ends here, and a new one starts.
    fn open(
        &mut self,
        product_id: ProductId,
        entry: Option<&str>,
        now: MonotonicMillis,
        ids: FreshIds,
        out: &mut Vec<VisitMessage>,
    ) {
        self.send_visit(now, out);
        self.state = State::NoVisit;
        let (Some(id), Some(event_id)) = (ids.visit, ids.event) else {
            return;
        };
        self.state = State::Open(Visit {
            id,
            product_id,
            opened: now,
            events: Vec::new(),
            bytes: 0,
            sent: 0,
            full: false,
            variants: BTreeMap::new(),
        });
        let opened = VisitEvent::ViewOpenedEvent {
            event: ViewOpenedEvent {
                id: event_id.0.to_string(),
                at: Some(0),
                data: ViewOpenedEventData {
                    product_id: product_id.to_string(),
                    entry: entry.filter(|entry| shop_value(entry)).map(str::to_owned),
                },
            },
        };
        self.record(opened, now, out);
    }

    /// A cart item or an order: it joins the visit of its product while the
    /// visit can take it, and goes alone otherwise.
    fn commerce(
        &mut self,
        item: &CommerceItem,
        now: MonotonicMillis,
        ids: FreshIds,
        out: &mut Vec<VisitMessage>,
        make: impl Fn(String, Option<i32>, AnalyticsProductSize) -> VisitEvent,
    ) {
        let (Some(data), Some(id)) = (product_size(item), ids.event) else {
            return;
        };
        let id = id.0.to_string();
        let at = self
            .visit_mut()
            .filter(|visit| visit.product_id.to_string() == item.product_id)
            .map(|visit| visit.seconds(now));
        let joined =
            at.is_some_and(|at| self.record(make(id.clone(), Some(at), data.clone()), now, out));
        if !joined {
            out.push(alone(make(id, None, data)));
        }
    }

    /// Adds an event to the visit; once the try-on closed, the visit goes
    /// out at once. False when there is no visit that can take it.
    fn record(
        &mut self,
        event: VisitEvent,
        now: MonotonicMillis,
        out: &mut Vec<VisitMessage>,
    ) -> bool {
        let Some(visit) = self.visit_mut() else {
            return false;
        };
        let added = match add(visit, event, now) {
            Ok(()) => true,
            Err(Refused::NoRoom) => false,
            Err(Refused::Expired) => {
                self.state = State::NoVisit;
                return false;
            }
        };
        if matches!(self.state, State::Closed(_)) {
            self.send_visit(now, out);
        }
        added
    }

    /// Sends the visit, whole, when it has grown since its last message.
    fn send_visit(&mut self, now: MonotonicMillis, out: &mut Vec<VisitMessage>) {
        let Some(visit) = self.visit_mut() else {
            return;
        };
        if visit.events.len() == visit.sent {
            return;
        }
        let age = visit.seconds(now);
        if age > MAX_AGE_SECONDS {
            self.state = State::NoVisit;
            return;
        }
        visit.sent = visit.events.len();
        out.push(VisitMessage {
            id: Some(visit.id.0.to_string()),
            age: Some(age),
            events: visit.events.clone(),
        });
    }
}

/// Adds an event to a visit. A full visit takes no more events, except its
/// closing: the last of the 256 places, and the bytes past the cap, stay
/// for it.
fn add(visit: &mut Visit, event: VisitEvent, now: MonotonicMillis) -> Result<(), Refused> {
    if visit.seconds(now) > MAX_AGE_SECONDS {
        return Err(Refused::Expired);
    }
    let closing = is_closing(&event);
    let places = if closing { MAX_EVENTS } else { MAX_EVENTS - 1 };
    if (visit.full && !closing) || visit.events.len() >= places {
        return Err(Refused::NoRoom);
    }
    // Sizes need not be ASCII: count the event's bytes as sent, and its comma.
    let bytes = visit
        .bytes
        .saturating_add(json_len(&event))
        .saturating_add(1);
    if !closing && visit.message_len(bytes) > MAX_BYTES {
        visit.full = true;
        return Err(Refused::NoRoom);
    }
    visit.events.push(event);
    visit.bytes = bytes;
    Ok(())
}

/// An event outside a visit: without its time.
fn alone(event: VisitEvent) -> VisitMessage {
    VisitMessage {
        id: None,
        age: None,
        events: vec![event],
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// The count of a visit's bytes is the message's exact length at the
    /// largest age, and an upper bound at every other.
    #[test]
    fn counts_the_bytes_of_the_message_as_sent() {
        let mut visit = Visit {
            id: RandomId::parse("6f9619ff-8b86-4011-b42d-00cf4fc964ff").unwrap(),
            product_id: ProductId(Uuid::nil()),
            opened: MonotonicMillis(0),
            events: Vec::new(),
            bytes: 0,
            sent: 0,
            full: false,
            variants: BTreeMap::new(),
        };
        for size in ["M", "Größe 36", "👗 36", "Size \"36\" \\ wide"] {
            let data = AnalyticsVariant {
                variant_id: Uuid::nil().to_string(),
                size: size.to_owned(),
                length: None,
            };
            let event = VisitEvent::VariantChangedEvent {
                event: VariantChangedEvent {
                    id: "1b4e28ba-2fa1-41d2-883f-0016d3cca427".to_owned(),
                    at: Some(1),
                    data,
                },
            };
            assert!(add(&mut visit, event, MonotonicMillis(1_000)).is_ok());
        }
        let message = |age| VisitMessage {
            id: Some(visit.id.0.to_string()),
            age: Some(age),
            events: visit.events.clone(),
        };
        assert_eq!(
            visit.message_len(visit.bytes),
            json_len(&message(MAX_AGE_SECONDS))
        );
        assert!(visit.message_len(visit.bytes) > json_len(&message(1)));
    }

    #[test]
    fn takes_only_version_4_ids() {
        assert!(RandomId::parse("1b4e28ba-2fa1-41d2-883f-0016d3cca427").is_some());
        // A version 8 UUID, as the state machine mints its own.
        assert!(RandomId::parse("1b4e28ba-2fa1-81d2-883f-0016d3cca427").is_none());
        assert!(RandomId::parse("not a uuid").is_none());
    }

    #[test]
    fn reads_shop_values_as_the_collector_does() {
        for value in [
            "shirt-1",
            "shop/item 1",
            "-leading",
            "product page",
            "36/38",
            "Größe 36",
        ] {
            assert!(shop_value(value), "{value}");
        }
        assert!(shop_value(&"😀".repeat(64)));
        for value in ["", "36\t38", "36\u{7f}", "36\u{85}", "shirt\n1"] {
            assert!(!shop_value(value), "{value:?}");
        }
        assert!(!shop_value(&"x".repeat(65)));
    }
}
