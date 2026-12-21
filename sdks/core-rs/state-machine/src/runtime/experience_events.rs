//! Public shopper events with the context of the commit that emitted them.

use crate::{
    BackendError, BodyEvent, CartRequest, DetachedStage, DeviceRecoveryEvent, DomainEvent, Effect,
    FlowEvent, FlowView, ForeignIds, JourneyEvent, JourneyStep, OperationId, PhotoEvent,
    PresentationEvent, ProductId, RefusalReason, SelectionEvent, SessionEvent,
    SizeRecommendationEvent, TryOnEvent, TryOnId, TryOnRequestFailure, TryOnRequestId,
    TryOnRequestOrigin, TryOnRequestStatus, UncertainWork, Variant, VariantId, WaitThreshold,
    WaitedWork,
};

#[derive(Clone, Debug, PartialEq)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Record))]
pub struct ExperienceEvent {
    pub product_id: ProductId,
    pub step: JourneyStep,
    pub fact: ExperienceFact,
}

#[derive(Clone, Debug, PartialEq)]
#[cfg_attr(feature = "uniffi", derive(uniffi::Enum))]
pub enum ExperienceFact {
    Journey {
        event: JourneyEvent,
    },
    ConsentGranted,
    SessionFailed {
        error: BackendError,
    },
    Photo {
        event: PhotoEvent,
        /// The photo's check had passed its deadline: only a failure can.
        timed_out: bool,
    },
    Height {
        event: BodyEvent,
        /// The height's write had passed its deadline: only a failure can.
        timed_out: bool,
    },
    /// The outcome of photo or height work became unknown. It can still
    /// settle later, as the work's own fact.
    OperationUncertain {
        work: UncertainWork,
        /// The work had passed its deadline.
        timed_out: bool,
    },
    /// A photo's check or a try-on's render still ran at a threshold of
    /// the shopper's wait: once per threshold and operation, for the
    /// shopper's try-ons and the background's alike.
    OperationWaited {
        work: WaitedWork,
        threshold: WaitThreshold,
    },
    DeviceRecovery {
        event: DeviceRecoveryEvent,
    },
    TryOnRequested {
        request_id: TryOnRequestId,
        variant_id: VariantId,
        origin: TryOnRequestOrigin,
        foreign_ids: ForeignIds,
    },
    /// A new try-on is being created for the request: once per try-on. A
    /// request answered from earlier try-ons, or one joining a try-on
    /// already being created, starts none.
    TryOnStarted {
        request_id: TryOnRequestId,
        variant_id: VariantId,
        origin: TryOnRequestOrigin,
    },
    TryOnResolved {
        request_id: TryOnRequestId,
        variant_id: VariantId,
        try_on_id: TryOnId,
    },
    TryOnRendered {
        variant_id: VariantId,
        try_on_id: TryOnId,
    },
    TryOnRefused {
        request_id: TryOnRequestId,
        variant_id: VariantId,
        reason: RefusalReason,
    },
    TryOnFailed {
        request_id: TryOnRequestId,
        variant_id: VariantId,
        failure: TryOnRequestFailure,
        /// The try-on being created for it had passed its deadline.
        timed_out: bool,
    },
    /// The outcome of the try-on a shopper's request waits for became
    /// unknown: once per try-on. It can still settle later, as
    /// `TryOnResolved` or `TryOnFailed`.
    TryOnUncertain {
        variant_id: VariantId,
        /// The try-on had passed its deadline.
        timed_out: bool,
    },
    /// The shopper let go of a try-on before it was shown. One detached
    /// while rendering can still report `TryOnResolved` later.
    TryOnDetached {
        request_id: TryOnRequestId,
        variant_id: VariantId,
        stage: DetachedStage,
    },
    AddToCartRequested {
        request: CartRequest,
    },
    /// The size evaluation for the product shown, once per evaluation and
    /// opening: when it arrives, and again when the flow opens while it
    /// holds one. It names only variants the product lists.
    SizesEvaluated {
        /// The variant the picker shows as recommended, if any: the same
        /// rule as the selection's `recommended_variant_id`.
        recommended: Option<Variant>,
        /// The variants the evaluation refuses to try on, in the product's
        /// order.
        refused: Vec<Variant>,
        /// No size can be tried on.
        no_suitable_size: bool,
    },
}

pub(super) fn committed(
    before: &FlowView,
    after: &FlowView,
    effects: &[Effect],
) -> Vec<ExperienceEvent> {
    let before_product = before.domain.product.as_ref().map(|product| product.id);
    let Some(current_product) = after
        .domain
        .product
        .as_ref()
        .map(|product| product.id)
        .or(before_product)
    else {
        return Vec::new();
    };
    let mut events: Vec<_> = effects
        .iter()
        .enumerate()
        .filter_map(|(index, effect)| {
            let mut product_id = current_product;
            let mut step = after.journey.step;
            let fact = match effect {
                Effect::DomainEvent {
                    event:
                        DomainEvent::Session {
                            event: SessionEvent::ConsentGranted,
                        },
                } => ExperienceFact::ConsentGranted,
                Effect::DomainEvent {
                    event:
                        DomainEvent::Session {
                            event: SessionEvent::Failed { error },
                        },
                } => ExperienceFact::SessionFailed { error: *error },
                Effect::DomainEvent {
                    event:
                        DomainEvent::SizeRecommendation {
                            event: SizeRecommendationEvent::Ready,
                        },
                } => {
                    let (product, fact) = sizes_evaluated(after)?;
                    product_id = product;
                    fact
                }
                Effect::DomainEvent {
                    event: DomainEvent::Photo { event },
                } => ExperienceFact::Photo {
                    event: event.clone(),
                    timed_out: matches!(event, PhotoEvent::Failed { operation, .. }
                        if timed_out(before, *operation)),
                },
                Effect::DomainEvent {
                    event: DomainEvent::Body { event },
                } => ExperienceFact::Height {
                    event: event.clone(),
                    timed_out: matches!(event, BodyEvent::SetHeightFailed { operation, .. }
                        if timed_out(before, *operation)),
                },
                Effect::DomainEvent {
                    event:
                        DomainEvent::OperationUncertain {
                            operation,
                            work: UncertainWork::RequestedTryOn,
                            ..
                        },
                } => {
                    let (product, fact) =
                        try_on_uncertain(after, *operation, timed_out(before, *operation))?;
                    product_id = product;
                    fact
                }
                Effect::DomainEvent {
                    event:
                        DomainEvent::OperationUncertain {
                            operation,
                            work,
                            product_id: affected,
                        },
                } if matches!(work, UncertainWork::Photo | UncertainWork::Height) => {
                    product_id = affected.unwrap_or(product_id);
                    ExperienceFact::OperationUncertain {
                        work: *work,
                        timed_out: timed_out(before, *operation),
                    }
                }
                Effect::DomainEvent {
                    event:
                        DomainEvent::OperationWaited {
                            work,
                            threshold,
                            product_id: affected,
                            ..
                        },
                } => {
                    product_id = affected.unwrap_or(product_id);
                    ExperienceFact::OperationWaited {
                        work: *work,
                        threshold: *threshold,
                    }
                }
                Effect::DomainEvent {
                    event:
                        DomainEvent::TryOn {
                            event:
                                TryOnEvent::RequestStarted {
                                    try_on_request_id,
                                    operation,
                                },
                        },
                } => {
                    let (product, fact) = try_on_started(
                        before,
                        after,
                        &effects[..index],
                        *try_on_request_id,
                        *operation,
                    )?;
                    product_id = product;
                    fact
                }
                Effect::DomainEvent {
                    event: DomainEvent::TryOn { event },
                } => {
                    let (product, fact) = try_on_event(before, event)?;
                    product_id = product;
                    fact
                }
                Effect::FlowEvent {
                    event: FlowEvent::Journey { event },
                } => {
                    if let JourneyEvent::Closed { step: closed, .. } = event {
                        step = (*closed)?;
                        product_id = before_product.unwrap_or(product_id);
                    }
                    ExperienceFact::Journey {
                        event: event.clone(),
                    }
                }
                Effect::FlowEvent {
                    event: FlowEvent::DeviceRecovery { event },
                } if *event != DeviceRecoveryEvent::PickerCancelled => {
                    ExperienceFact::DeviceRecovery { event: *event }
                }
                Effect::FlowEvent {
                    event:
                        FlowEvent::Selection {
                            event: SelectionEvent::AddToCartRequested { request },
                        },
                } => {
                    product_id = request.product_id;
                    ExperienceFact::AddToCartRequested {
                        request: request.clone(),
                    }
                }
                Effect::FlowEvent {
                    event:
                        FlowEvent::Presentation {
                            event:
                                PresentationEvent::TryOnRequested {
                                    product_id: product,
                                    variant_id,
                                    try_on_request_id,
                                    origin,
                                    foreign_ids,
                                },
                        },
                } => {
                    product_id = *product;
                    step = before
                        .journey
                        .last_visible_step
                        .unwrap_or(before.journey.step);
                    ExperienceFact::TryOnRequested {
                        request_id: *try_on_request_id,
                        variant_id: *variant_id,
                        origin: *origin,
                        foreign_ids: foreign_ids.clone(),
                    }
                }
                _ => return None,
            };
            Some(ExperienceEvent {
                product_id,
                step,
                fact,
            })
        })
        .collect();
    // Every opening stands on its own: one that finds an evaluation already
    // held, and gets no new one, announces it right after opening.
    let opened = events.iter().position(|event| {
        matches!(
            event.fact,
            ExperienceFact::Journey {
                event: JourneyEvent::Opened { .. }
            }
        )
    });
    let evaluated = events
        .iter()
        .any(|event| matches!(event.fact, ExperienceFact::SizesEvaluated { .. }));
    if let Some(index) = opened
        && !evaluated
        && let Some((product_id, fact)) = sizes_evaluated(after)
    {
        let step = events[index].step;
        events.insert(
            index + 1,
            ExperienceEvent {
                product_id,
                step,
                fact,
            },
        );
    }
    events
}

/// The evaluation the flow holds for the product shown, by the product's own
/// variants, with the variant the picker shows as recommended.
fn sizes_evaluated(view: &FlowView) -> Option<(ProductId, ExperienceFact)> {
    let recommendation = view.domain.size_recommendation.as_ref()?;
    let product = view
        .domain
        .product
        .as_ref()
        .filter(|product| product.id == recommendation.key.product_id)?;
    let fact = ExperienceFact::SizesEvaluated {
        recommended: view
            .recommended_variant_id
            .and_then(|id| product.variant(id))
            .cloned(),
        refused: product
            .variants
            .iter()
            .filter(|variant| recommendation.refuses(variant.id))
            .cloned()
            .collect(),
        no_suitable_size: recommendation.no_suitable_size,
    };
    Some((product.id, fact))
}

/// The request a new try-on now serves, unless the try-on was already being
/// created for another request, before this commit or earlier in it.
fn try_on_started(
    before: &FlowView,
    after: &FlowView,
    earlier: &[Effect],
    request_id: TryOnRequestId,
    operation: OperationId,
) -> Option<(ProductId, ExperienceFact)> {
    let running = before.domain.try_on_requests.iter().any(|request| {
        matches!(&request.status, TryOnRequestStatus::Running { operation: o } if *o == operation)
    });
    let started = earlier.iter().any(|effect| {
        matches!(
            effect,
            Effect::DomainEvent {
                event: DomainEvent::TryOn {
                    event: TryOnEvent::RequestStarted { operation: o, .. },
                },
            } if *o == operation
        )
    });
    if running || started {
        return None;
    }
    let request = after
        .domain
        .try_on_requests
        .iter()
        .find(|request| request.id == request_id)?;
    Some((
        request.product_id,
        ExperienceFact::TryOnStarted {
            request_id,
            variant_id: request.variant_id,
            origin: request.origin?,
        },
    ))
}

/// The variant of the try-on a shopper's request waits for, whose outcome
/// became unknown.
fn try_on_uncertain(
    after: &FlowView,
    operation: OperationId,
    timed_out: bool,
) -> Option<(ProductId, ExperienceFact)> {
    let running = TryOnRequestStatus::Running { operation };
    let request = after
        .domain
        .try_on_requests
        .iter()
        .find(|request| request.origin.is_some() && request.status == running)?;
    Some((
        request.product_id,
        ExperienceFact::TryOnUncertain {
            variant_id: request.variant_id,
            timed_out,
        },
    ))
}

/// Whether the operation had passed its deadline before this commit: a
/// failure or unknown outcome it ends with is a timeout.
fn timed_out(before: &FlowView, operation: OperationId) -> bool {
    before.domain.timed_out_operations.contains(&operation)
}

fn try_on_event(before: &FlowView, event: &TryOnEvent) -> Option<(ProductId, ExperienceFact)> {
    match event {
        TryOnEvent::Created {
            product_id, try_on, ..
        } => Some((
            *product_id,
            ExperienceFact::TryOnRendered {
                variant_id: try_on.key.variant_id,
                try_on_id: try_on.id,
            },
        )),
        TryOnEvent::RequestResolved {
            try_on_request_id,
            context,
            try_on_id,
        } if context.origin.is_some() => Some((
            context.product_id,
            ExperienceFact::TryOnResolved {
                request_id: *try_on_request_id,
                variant_id: context.variant_id,
                try_on_id: *try_on_id,
            },
        )),
        TryOnEvent::RequestRefused {
            try_on_request_id,
            context,
            reason,
        } if context.origin.is_some() => Some((
            context.product_id,
            ExperienceFact::TryOnRefused {
                request_id: *try_on_request_id,
                variant_id: context.variant_id,
                reason: *reason,
            },
        )),
        TryOnEvent::RequestFailed {
            try_on_request_id,
            context,
            failure,
        } if context.origin.is_some() => {
            let request_id = *try_on_request_id;
            let variant_id = context.variant_id;
            let fact = match *failure {
                TryOnRequestFailure::SizeRestricted { reason } => ExperienceFact::TryOnRefused {
                    request_id,
                    variant_id,
                    reason,
                },
                failure => ExperienceFact::TryOnFailed {
                    request_id,
                    variant_id,
                    failure,
                    // The operation that was creating its try-on, if one was.
                    timed_out: before.domain.try_on_requests.iter().any(|request| {
                        request.id == request_id
                            && matches!(request.status, TryOnRequestStatus::Running { operation }
                                if timed_out(before, operation))
                    }),
                },
            };
            Some((context.product_id, fact))
        }
        TryOnEvent::RequestDetached {
            try_on_request_id,
            context,
            stage,
        } if context.origin.is_some() => Some((
            context.product_id,
            ExperienceFact::TryOnDetached {
                request_id: *try_on_request_id,
                variant_id: context.variant_id,
                stage: *stage,
            },
        )),
        _ => None,
    }
}

/// Close projection when the host failed before the flow could commit a close.
#[cfg_attr(feature = "uniffi", uniffi::export)]
pub fn experience_close_after_host_failure(before: FlowView) -> Option<ExperienceEvent> {
    let step = before.journey.last_visible_step?;
    Some(ExperienceEvent {
        product_id: before.domain.product?.id,
        step,
        fact: ExperienceFact::Journey {
            event: JourneyEvent::Closed {
                step: Some(step),
                presented: before.journey.last_presented,
            },
        },
    })
}
