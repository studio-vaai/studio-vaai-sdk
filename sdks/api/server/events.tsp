import "../analytics/events.tsp";
import "./core.tsp";

using TypeSpec.Http;
using TypeSpec.OpenAPI;

namespace StudioVaaiServer {
  const eventId = "UUID v4, created when the step happens and kept with it. A retry sends the same `id`: events with the same `id` are deduplicated.";

  // The events of the analytics event list, shared with the client API, without `at`: studio
  // vaai times each event when it arrives. `cart-item-add-requested` happens in the studio vaai
  // widget only.
  // `photo-submitted` is left out until it is decided for server sessions.
  model EntrypointShownEvent is StudioVaaiAnalyticsEvents.EntrypointShownEvent;
  model ExperimentAssignedEvent is StudioVaaiAnalyticsEvents.ExperimentAssignedEvent;
  model ViewOpenedEvent is StudioVaaiAnalyticsEvents.ViewOpenedEvent<{}>;
  model ViewClosedEvent is StudioVaaiAnalyticsEvents.ViewClosedEvent<{}>;
  model IntroShownEvent is StudioVaaiAnalyticsEvents.IntroShownEvent<{}>;
  model ConsentGrantedEvent is StudioVaaiAnalyticsEvents.ConsentGrantedEvent<{}>;
  model SessionFailedEvent is StudioVaaiAnalyticsEvents.SessionFailedEvent<{}>;
  model PhotoSourceOpenedEvent is StudioVaaiAnalyticsEvents.PhotoSourceOpenedEvent<{}>;
  model PhotoSourceCancelledEvent is StudioVaaiAnalyticsEvents.PhotoSourceCancelledEvent<{}>;
  model PhotoSourceFailedEvent is StudioVaaiAnalyticsEvents.PhotoSourceFailedEvent<{}>;
  model PhotoAcceptedEvent is StudioVaaiAnalyticsEvents.PhotoAcceptedEvent<{}>;
  model PhotoRejectedEvent is StudioVaaiAnalyticsEvents.PhotoRejectedEvent<{}>;
  model PhotoFailedEvent is StudioVaaiAnalyticsEvents.PhotoFailedEvent<{}>;
  model HeightStepShownEvent is StudioVaaiAnalyticsEvents.HeightStepShownEvent<{}>;
  model HeightSetEvent is StudioVaaiAnalyticsEvents.HeightSetEvent<{}>;
  model HeightFailedEvent is StudioVaaiAnalyticsEvents.HeightFailedEvent<{}>;
  model VariantSelectionShownEvent is StudioVaaiAnalyticsEvents.VariantSelectionShownEvent<{}>;
  model SizesEvaluatedEvent is StudioVaaiAnalyticsEvents.SizesEvaluatedEvent<{}>;
  model VariantChangedEvent is StudioVaaiAnalyticsEvents.VariantChangedEvent<{}>;
  model TryOnStartedEvent is StudioVaaiAnalyticsEvents.TryOnStartedEvent<{}>;
  model TryOnRefusedEvent is StudioVaaiAnalyticsEvents.TryOnRefusedEvent<{}>;
  model TryOnFailedEvent is StudioVaaiAnalyticsEvents.TryOnFailedEvent<{}>;
  model TryOnResultShownEvent is StudioVaaiAnalyticsEvents.TryOnResultShownEvent<{}>;
  model CartItemAddedEvent is StudioVaaiAnalyticsEvents.CartItemAddedEvent<{}>;
  model OrderPlacedEvent is StudioVaaiAnalyticsEvents.OrderPlacedEvent<{}>;

  // Where the shared list speaks of the browser, the server API says what holds for a shop's
  // servers.
  @@doc(ViewOpenedEvent, "The widget opens.");
  @@doc(CartItemAddedEvent, "The shop's cart confirms the item.");
  @@doc(OrderPlacedEvent, "The shop confirms the order. Send one event per ordered product and size.");
  @@doc(EntrypointShownEvent.id, eventId);
  @@doc(ExperimentAssignedEvent.id, eventId);
  @@doc(ViewOpenedEvent.id, eventId);
  @@doc(ViewClosedEvent.id, eventId);
  @@doc(IntroShownEvent.id, eventId);
  @@doc(ConsentGrantedEvent.id, eventId);
  @@doc(SessionFailedEvent.id, eventId);
  @@doc(PhotoSourceOpenedEvent.id, eventId);
  @@doc(PhotoSourceCancelledEvent.id, eventId);
  @@doc(PhotoSourceFailedEvent.id, eventId);
  @@doc(PhotoAcceptedEvent.id, eventId);
  @@doc(PhotoRejectedEvent.id, eventId);
  @@doc(PhotoFailedEvent.id, eventId);
  @@doc(HeightStepShownEvent.id, eventId);
  @@doc(HeightSetEvent.id, eventId);
  @@doc(HeightFailedEvent.id, eventId);
  @@doc(VariantSelectionShownEvent.id, eventId);
  @@doc(SizesEvaluatedEvent.id, eventId);
  @@doc(VariantChangedEvent.id, eventId);
  @@doc(TryOnStartedEvent.id, eventId);
  @@doc(TryOnRefusedEvent.id, eventId);
  @@doc(TryOnFailedEvent.id, eventId);
  @@doc(TryOnResultShownEvent.id, eventId);
  @@doc(CartItemAddedEvent.id, eventId);
  @@doc(OrderPlacedEvent.id, eventId);

  @doc("One step of a shopper's visit that the shop saw, as the event catalogue defines it.")
  union ReportedEvent {
    EntrypointShownEvent,
    ExperimentAssignedEvent,
    ViewOpenedEvent,
    ViewClosedEvent,
    IntroShownEvent,
    ConsentGrantedEvent,
    SessionFailedEvent,
    PhotoSourceOpenedEvent,
    PhotoSourceCancelledEvent,
    PhotoSourceFailedEvent,
    PhotoAcceptedEvent,
    PhotoRejectedEvent,
    PhotoFailedEvent,
    HeightStepShownEvent,
    HeightSetEvent,
    HeightFailedEvent,
    VariantSelectionShownEvent,
    SizesEvaluatedEvent,
    VariantChangedEvent,
    TryOnStartedEvent,
    TryOnRefusedEvent,
    TryOnFailedEvent,
    TryOnResultShownEvent,
    CartItemAddedEvent,
    OrderPlacedEvent,
  }

  @doc("Steps the shop saw, for one session or for none.")
  model ReportEventsBody {
    @doc("The session the steps belong to, also once it has ended, such as for an order placed later. Leave it out for steps without a session.")
    sessionId?: string;

    @doc("1 to 256 events in the order they happened. No event `id` appears twice.")
    @minItems(1)
    @maxItems(256)
    events: ReportedEvent[];
  }

  @doc("An accepted event that studio vaai leaves out, and why.")
  model IgnoredEvent {
    @doc("The event's `id`.")
    @format("uuid")
    id: string;

    @doc("`recorded-by-studio-vaai`: studio vaai handles this step itself and doesn't need the shop's event. `analytics-objection`: the shopper objected to analytics visits.")
    reason: "recorded-by-studio-vaai" | "analytics-objection";
  }

  @doc("The events were accepted.")
  model ReportedEvents {
    @doc("The accepted events that studio vaai leaves out, each with the reason. The others are not kept yet either, so an empty list doesn't mean that they were kept.")
    ignored: IgnoredEvent[];
  }

  @doc("Report the steps of a visit that happen in the shop, such as an order.")
  @tag("analytics")
  interface Events {
    @post
    @route("/events")
    @operationId("reportEvents")
    @summary("Report events")
    @doc("Report steps the shop saw, such as a cart item or an order. One invalid event refuses the whole request, and so does an event whose `name` the list doesn't have. Fields the list doesn't name are dropped. Reporting doesn't extend the session. The events are checked and accepted, but not kept yet, so they don't appear in the admin's Analytics. You can send them already.")
    reportEvents(...ApiVersionHeader, @body body: ReportEventsBody):
      | {
          ...NoStoreResponseHeaders;
          @statusCode _: 202;
          @body result: ReportedEvents;
        }
      | ProblemResponse<400, InvalidSessionIdProblem>
      | ProblemResponse<404, SessionNotFoundProblem>
      | AuthenticatedProblemResponses;
  }
}
