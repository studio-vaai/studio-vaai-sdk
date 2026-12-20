import "@typespec/http";
import "@typespec/openapi";

using TypeSpec.Http;
using TypeSpec.OpenAPI;

@service(#{ title: "studio vaai Analytics API" })
@OpenAPI.info(#{
  version: "2026-11-20",
})
@server("https://a.studio-vaai.com", "Analytics")
@useAuth(NoAuth)
namespace StudioVaaiAnalytics {
  union AnalyticsStep {
    "entry", "intro", "image-record", "image-upload", "image-rejection",
    "height", "variant-selection", "try-on",
  }

  union AnalyticsImageSource { "intro", "variant-selection", "image-rejection", "height" }

  @minLength(1) @maxLength(64) @pattern("^[A-Za-z0-9][A-Za-z0-9_.:-]*$") scalar CatalogKey extends string;
  @minLength(1) @maxLength(64) @pattern("^[A-Za-z0-9][A-Za-z0-9_.:-]*$") scalar AnalyticsLabel extends string;
  @minValue(0) @maxValue(32) scalar CappedCount extends int32;

  model AnalyticsProductData {
    /** Catalog product associated with this event. */
    `product-id`: CatalogKey;
  }

  model AnalyticsVariantData {
    ...AnalyticsProductData;
    /** Canonical variant ID, where supplied by the SDK. */
    `variant-id`?: CatalogKey;
    /** Catalog size, colorway, waist or length supplied by an existing host callback. */
    `variant-size`?: CatalogKey;
    `variant-colorway`?: CatalogKey;
    `variant-waist`?: CatalogKey;
    `variant-length`?: CatalogKey;
  }

  /** A try-on entry point becomes visible. */
  @extension("x-event-group", "Storefront")
  model EntrypointImpression {
    name: "entrypoint-impression";
    data: { ...AnalyticsProductData; entry: AnalyticsLabel; };
  }

  /** A try-on entry point activates. */
  @extension("x-event-group", "Storefront")
  model EntrypointClicked {
    name: "entrypoint-clicked";
    data: { ...AnalyticsProductData; entry: AnalyticsLabel; };
  }

  /** A widget opens or resumes. */
  @extension("x-event-group", "Storefront")
  model WidgetOpened {
    name: "widget-opened";
    data: { ...AnalyticsProductData; entry?: AnalyticsLabel; };
  }

  /** The introduction opens. */
  @extension("x-event-group", "Setup")
  model IntroOpened {
    name: "intro-opened";
    data: { ...AnalyticsProductData; source: AnalyticsStep; };
  }

  /** The widget acknowledges the photo and body processing consent action. */
  @extension("x-event-group", "Setup")
  model ConsentGranted {
    name: "consent-granted";
    data: AnalyticsProductData;
  }

  /** The shopper launches the camera flow. */
  @extension("x-event-group", "Setup")
  model ImageRecordInitiated {
    name: "image-record-initiated";
    data: { ...AnalyticsProductData; source: AnalyticsImageSource; };
  }

  /** The shopper cancels the camera flow. */
  @extension("x-event-group", "Setup")
  model ImageRecordAborted {
    name: "image-record-aborted";
    data: { ...AnalyticsProductData; source: AnalyticsImageSource; };
  }

  /** The shopper launches the photo picker. */
  @extension("x-event-group", "Setup")
  model ImageUploadInitiated {
    name: "image-upload-initiated";
    data: { ...AnalyticsProductData; source: AnalyticsImageSource; };
  }

  /** The shopper cancels the photo picker. */
  @extension("x-event-group", "Setup")
  model ImageUploadAborted {
    name: "image-upload-aborted";
    data: { ...AnalyticsProductData; source: AnalyticsImageSource; };
  }

  /** Photo processing succeeds. */
  @extension("x-event-group", "Setup")
  model ImageUploaded {
    name: "image-uploaded";
    data: { ...AnalyticsProductData; `image-source`: "record-self-timer" | "record-system-dialog" | "select"; };
  }

  /** Photo processing rejects the photo. */
  @extension("x-event-group", "Setup")
  model PhotoRejected {
    name: "photo-rejected";
    data: { ...AnalyticsProductData; method: "camera" | "picker"; };
  }

  /** The widget acknowledges a height confirmation. */
  @extension("x-event-group", "Setup")
  model HeightEntered {
    name: "height-entered";
    data: AnalyticsProductData;
  }

  /** The widget opens the height step. */
  @extension("x-event-group", "Setup")
  model HeightStepOpened {
    name: "height-step-opened";
    data: { ...AnalyticsProductData; source: AnalyticsStep; };
  }

  /** The variant selection screen opens. */
  @extension("x-event-group", "Try-on")
  model VariantSelectionInitiated {
    name: "variant-selection-initiated";
    data: { ...AnalyticsProductData; source: AnalyticsStep; via?: "back" | "go-to-product-overview"; };
  }

  /** The selection changes to a different variant. */
  @extension("x-event-group", "Try-on")
  model VariantChanged {
    name: "variant-changed";
    data: AnalyticsVariantData;
  }

  /** The widget requests a try-on. */
  @extension("x-event-group", "Try-on")
  model TryOnInitiated {
    name: "try-on-initiated";
    data: { ...AnalyticsVariantData; origin?: "shopper" | "automatic"; };
  }

  /** The shopper selects a fit-gated size. */
  @extension("x-event-group", "Try-on")
  model GatedSizeSelected {
    name: "gated-size-selected";
    data: AnalyticsProductData;
  }

  /** A distinct try-on result is shown in the widget. */
  @extension("x-event-group", "Try-on")
  model TryOnPresented {
    name: "try-on-presented";
    data: AnalyticsVariantData;
  }

  /** An open widget closes. */
  @extension("x-event-group", "Try-on")
  model ViewClosed {
    name: "view-closed";
    data: { ...AnalyticsProductData; `current-step`: AnalyticsStep; `result-displayed`?: boolean; };
  }

  /** An operation fails, detaches or has an unknown outcome. Slow and deadline signals can be counted independently. */
  @extension("x-event-group", "Try-on")
  model ExperienceOperationFailed {
    name: "experience-operation-failed";
    data: { ...AnalyticsProductData; work: "session" | "height" | "camera" | "capture" | "picker" | "photo" | "try-on"; outcome: "failed" | "uncertain" | "detached" | "in_progress"; reason?: "deadline" | "slow"; `current-step`: AnalyticsStep; };
  }

  /** A bounded summary for one observed open and product. */
  @extension("x-event-group", "Try-on")
  model ExperienceSummary {
    name: "experience-summary";
    data: {
      ...AnalyticsProductData;
      entry?: AnalyticsLabel;
      `reached-intro`: boolean;
      `granted-consent`: boolean;
      `accepted-photo`: boolean;
      `confirmed-height`: boolean;
      `reached-selection`: boolean;
      `requested-try-on`: boolean;
      `presented-result`: boolean;
      `requested-cart`: boolean;
      `try-on-count`: CappedCount;
      `distinct-sizes`?: CappedCount;
      `distinct-colors`?: CappedCount;
      `distinct-waists`?: CappedCount;
      `distinct-lengths`?: CappedCount;
      `time-to-result`?: "lt-10s" | "10-29s" | "30-59s" | "60-119s" | "120s-plus";
    };
  }

  /** One distinct recommended and presented size pair in an open product experience, or a confirmed cart addition. Axis values are shop catalog identifiers. Omitted axes remain unobserved. */
  @extension("x-event-group", "Try-on")
  model SizeCompared {
    name: "size-compared";
    data: {
      ...AnalyticsProductData;
      measure: "tried" | "cart";
      `recommended-size`?: CatalogKey;
      `observed-size`?: CatalogKey;
      `recommended-length`?: CatalogKey;
      `observed-length`?: CatalogKey;
    };
  }

  /** The widget hands a cart request to the host. */
  @extension("x-event-group", "Commerce")
  model CartRequested {
    name: "cart-requested";
    data: AnalyticsVariantData;
  }

  /** The host reports a successful cart addition. */
  @extension("x-event-group", "Commerce")
  model CartItemAdded {
    name: "cart-item-added";
    data: AnalyticsVariantData;
  }

  /** The host reports one purchased variant. */
  @extension("x-event-group", "Commerce")
  model OrderPlaced {
    name: "order-placed";
    data: AnalyticsVariantData;
  }

  /** An eligible rollout decision is observed. */
  @extension("x-event-group", "Rollout")
  model ExperimentAssigned {
    name: "experiment-assigned";
    data: { experiment: "try-on-enabled"; variant: "enabled" | "disabled"; };
  }

  /** An event occurrence, with only its declared data fields. */
  union AnalyticsEvent {
    EntrypointImpression, EntrypointClicked, WidgetOpened, IntroOpened, ConsentGranted,
    ImageRecordInitiated, ImageRecordAborted, ImageUploadInitiated, ImageUploadAborted,
    ImageUploaded, PhotoRejected, HeightEntered, HeightStepOpened, VariantSelectionInitiated,
    VariantChanged, TryOnInitiated, GatedSizeSelected, TryOnPresented, ViewClosed,
    ExperienceOperationFailed, ExperienceSummary, SizeCompared, CartRequested, CartItemAdded, OrderPlaced,
    ExperimentAssigned,
  }

  model AnalyticsEventRequest {
    /** UUID v4 generated for this occurrence only. Reuse only when repeating the same request. */
    @format("uuid")
    eventId: string;
    event: AnalyticsEvent;
  }

  @error
  model AnalyticsEventProblem {
    title: string;
    kind:
        | "invalid-event"
        | "invalid-client-key"
        | "origin-forbidden"
        | "event-id-conflict"
        | "event-too-large"
        | "unsupported-media-type"
        | "upstream-delivery-failed"
        | "collector-unavailable";
  }

  model AnalyticsEventError {
    @statusCode status: 400 | 401 | 403 | 409 | 413 | 415 | 502 | 503;
    @header contentType: "application/problem+json";
    @body body: AnalyticsEventProblem;
  }

  // Visits: events are sent as visits. A visit is every event of one opening of the
  // widget, sent as one message. Events that belong to no visit are sent alone.

  /** Whole seconds since the visit started, at most four hours. */
  @minValue(0) @maxValue(14400) scalar AnalyticsVisitSeconds extends int32;

  /**
   * A value the shop writes itself: a product ID, an entry point's label, a size or a length,
   * such as `shirt-1`, `product page`, `M`, `36/38` or `One Size`. Text of 1 to 64 characters,
   * without control characters such as line breaks or tabs.
   */
  @minLength(1) @maxLength(64) @pattern("^[^\\u0000-\\u001F\\u007F-\\u009F]+$")
  scalar AnalyticsShopValue extends string;

  /** `camera` or `library`: a photo from the device's photo library. */
  union AnalyticsPhotoSource { "camera", "library" }

  /** `error`: it broke. `timeout`: no answer in time. `unknown-outcome`: the request was sent, but whether it worked is not known. */
  union AnalyticsFailureReason { "error", "timeout", "unknown-outcome" }

  /** The rule that refused a try-on. Today there is one, the fit gate. */
  union AnalyticsRefusalReason { "fit-gate" }

  /** The screen that was showing. */
  union AnalyticsViewStep { "intro", "photo", "height", "variant-selection", "try-on" }

  /** The event's own ID. */
  model AnalyticsEventId {
    /**
     * UUID v4 created in memory when the event happens and kept with the event. Every message
     * that holds the event sends the same `id`; events with the same `id` are deduplicated. Never
     * store it on the device.
     */
    @format("uuid")
    id: string;
  }

  /** Seconds since the visit started. Required in a visit, absent in an event sent alone. */
  model AnalyticsVisitTime {
    at?: AnalyticsVisitSeconds;
  }

  /** A variant: its ID with its size, and its length where the product has one. */
  model AnalyticsVariant {
    `variant-id`: CatalogKey;
    size: AnalyticsShopValue;
    length?: AnalyticsShopValue;
  }

  /**
   * A product with its size, and its length where the product has one. A shop's cart or checkout
   * knows these, not the variant ID. Events that can be sent alone name the product, because no
   * `view-opened` does.
   */
  model AnalyticsProductSize {
    `product-id`: AnalyticsShopValue;
    size: AnalyticsShopValue;
    length?: AnalyticsShopValue;
  }

  /** The try-on button appears on a product page. */
  @extension("x-event-group", "Storefront")
  @extension("x-event-placement", "alone")
  model EntrypointShownEvent {
    name: "entrypoint-shown";
    ...AnalyticsEventId;
    data: { `product-id`: AnalyticsShopValue; entry: AnalyticsShopValue; };
  }

  /** The shop puts the shopper into an A/B group. */
  @extension("x-event-group", "Storefront")
  @extension("x-event-placement", "alone")
  model ExperimentAssignedEvent {
    name: "experiment-assigned";
    ...AnalyticsEventId;
    data: { experiment: "try-on-enabled"; variant: "enabled" | "disabled"; };
  }

  /** The widget opens. Starts the visit, at 0. */
  @extension("x-event-group", "Storefront")
  @extension("x-event-placement", "visit")
  model ViewOpenedEvent {
    name: "view-opened";
    ...AnalyticsEventId;
    ...AnalyticsVisitTime;
    data: { `product-id`: AnalyticsShopValue; entry?: AnalyticsShopValue; };
  }

  /** The widget closes. */
  @extension("x-event-group", "Storefront")
  @extension("x-event-placement", "visit")
  model ViewClosedEvent {
    name: "view-closed";
    ...AnalyticsEventId;
    ...AnalyticsVisitTime;
    data: { step: AnalyticsViewStep; };
  }

  /** The intro screen appears. */
  @extension("x-event-group", "Intro and session")
  @extension("x-event-placement", "visit")
  model IntroShownEvent {
    name: "intro-shown";
    ...AnalyticsEventId;
    ...AnalyticsVisitTime;
  }

  /** The shopper gives consent and the session is created. */
  @extension("x-event-group", "Intro and session")
  @extension("x-event-placement", "visit")
  model ConsentGrantedEvent {
    name: "consent-granted";
    ...AnalyticsEventId;
    ...AnalyticsVisitTime;
  }

  /** The session could not be created. */
  @extension("x-event-group", "Intro and session")
  @extension("x-event-placement", "visit")
  model SessionFailedEvent {
    name: "session-failed";
    ...AnalyticsEventId;
    ...AnalyticsVisitTime;
    data: { reason: AnalyticsFailureReason; };
  }

  /** The shopper chooses the camera or the photo library. */
  @extension("x-event-group", "Photo")
  @extension("x-event-placement", "visit")
  model PhotoSourceOpenedEvent {
    name: "photo-source-opened";
    ...AnalyticsEventId;
    ...AnalyticsVisitTime;
    data: { source: AnalyticsPhotoSource; };
  }

  /** The camera or the photo library is left without a photo. */
  @extension("x-event-group", "Photo")
  @extension("x-event-placement", "visit")
  model PhotoSourceCancelledEvent {
    name: "photo-source-cancelled";
    ...AnalyticsEventId;
    ...AnalyticsVisitTime;
    data: { source: AnalyticsPhotoSource; };
  }

  /** The camera or the photo library did not work, for example without permission. */
  @extension("x-event-group", "Photo")
  @extension("x-event-placement", "visit")
  model PhotoSourceFailedEvent {
    name: "photo-source-failed";
    ...AnalyticsEventId;
    ...AnalyticsVisitTime;
    data: { source: AnalyticsPhotoSource; reason: AnalyticsFailureReason; };
  }

  /** The photo passed our checks. */
  @extension("x-event-group", "Photo")
  @extension("x-event-placement", "visit")
  model PhotoAcceptedEvent {
    name: "photo-accepted";
    ...AnalyticsEventId;
    ...AnalyticsVisitTime;
    data?: { source?: AnalyticsPhotoSource; };
  }

  /** The photo did not pass our checks. */
  @extension("x-event-group", "Photo")
  @extension("x-event-placement", "visit")
  model PhotoRejectedEvent {
    name: "photo-rejected";
    ...AnalyticsEventId;
    ...AnalyticsVisitTime;
    data?: { source?: AnalyticsPhotoSource; };
  }

  /** The photo check broke. There is no answer about the photo. */
  @extension("x-event-group", "Photo")
  @extension("x-event-placement", "visit")
  model PhotoFailedEvent {
    name: "photo-failed";
    ...AnalyticsEventId;
    ...AnalyticsVisitTime;
    data: { reason: AnalyticsFailureReason; };
  }

  /** The height screen appears. */
  @extension("x-event-group", "Height")
  @extension("x-event-placement", "visit")
  model HeightStepShownEvent {
    name: "height-step-shown";
    ...AnalyticsEventId;
    ...AnalyticsVisitTime;
  }

  /** The height was applied. The event never holds the height. */
  @extension("x-event-group", "Height")
  @extension("x-event-placement", "visit")
  model HeightSetEvent {
    name: "height-set";
    ...AnalyticsEventId;
    ...AnalyticsVisitTime;
  }

  /** The height could not be saved. */
  @extension("x-event-group", "Height")
  @extension("x-event-placement", "visit")
  model HeightFailedEvent {
    name: "height-failed";
    ...AnalyticsEventId;
    ...AnalyticsVisitTime;
    data: { reason: AnalyticsFailureReason; };
  }

  /** The screen for size and colour appears. */
  @extension("x-event-group", "Selection and sizes")
  @extension("x-event-placement", "visit")
  model VariantSelectionShownEvent {
    name: "variant-selection-shown";
    ...AnalyticsEventId;
    ...AnalyticsVisitTime;
  }

  /** The size evaluation arrives. Sizes are the shop's own size values. */
  @extension("x-event-group", "Selection and sizes")
  @extension("x-event-placement", "visit")
  model SizesEvaluatedEvent {
    name: "sizes-evaluated";
    ...AnalyticsEventId;
    ...AnalyticsVisitTime;
    data: {
      /** The size that fits best, when the evaluation names one. */
      `recommended-size`?: AnalyticsShopValue;
      /** The sizes our rules refuse to try on. Empty when none is refused. */
      @maxItems(64) `refused-sizes`: AnalyticsShopValue[];
      /** `true` when no size can be tried on. */
      `no-suitable-size`?: boolean;
    };
  }

  /** The shopper picks another variant. */
  @extension("x-event-group", "Selection and sizes")
  @extension("x-event-placement", "visit")
  model VariantChangedEvent {
    name: "variant-changed";
    ...AnalyticsEventId;
    ...AnalyticsVisitTime;
    data: AnalyticsVariant;
  }

  /** A new try-on begins. A repeated request does not count. */
  @extension("x-event-group", "Try-on")
  @extension("x-event-placement", "visit")
  model TryOnStartedEvent {
    name: "try-on-started";
    ...AnalyticsEventId;
    ...AnalyticsVisitTime;
    data: { ...AnalyticsVariant; origin?: "shopper" | "automatic"; };
  }

  /** Our rules refuse the try-on. */
  @extension("x-event-group", "Try-on")
  @extension("x-event-placement", "visit")
  model TryOnRefusedEvent {
    name: "try-on-refused";
    ...AnalyticsEventId;
    ...AnalyticsVisitTime;
    data: { ...AnalyticsVariant; reason: AnalyticsRefusalReason; };
  }

  /** The try-on broke. There is no answer about the size. */
  @extension("x-event-group", "Try-on")
  @extension("x-event-placement", "visit")
  model TryOnFailedEvent {
    name: "try-on-failed";
    ...AnalyticsEventId;
    ...AnalyticsVisitTime;
    data: { ...AnalyticsVariant; reason: AnalyticsFailureReason; };
  }

  /** The shopper sees the finished image. */
  @extension("x-event-group", "Try-on")
  @extension("x-event-placement", "visit")
  model TryOnResultShownEvent {
    name: "try-on-result-shown";
    ...AnalyticsEventId;
    ...AnalyticsVisitTime;
    data: AnalyticsVariant;
  }

  /** The cart button in the widget is clicked. */
  @extension("x-event-group", "Cart and order")
  @extension("x-event-placement", "visit")
  model CartItemAddRequestedEvent {
    name: "cart-item-add-requested";
    ...AnalyticsEventId;
    ...AnalyticsVisitTime;
    data: AnalyticsVariant;
  }

  /** The shop's cart confirms the item. Use the visit while its page is still open. */
  @extension("x-event-group", "Cart and order")
  @extension("x-event-placement", "either")
  model CartItemAddedEvent {
    name: "cart-item-added";
    ...AnalyticsEventId;
    ...AnalyticsVisitTime;
    data: AnalyticsProductSize;
  }

  /**
   * The shop confirms the order. Send one event per ordered product and size. Use the visit while
   * its page is still open.
   */
  @extension("x-event-group", "Cart and order")
  @extension("x-event-placement", "either")
  model OrderPlacedEvent {
    name: "order-placed";
    ...AnalyticsEventId;
    ...AnalyticsVisitTime;
    data: AnalyticsProductSize;
  }

  /** One event of a visit, or one event sent alone. */
  union VisitEvent {
    EntrypointShownEvent, ExperimentAssignedEvent, ViewOpenedEvent, ViewClosedEvent,
    IntroShownEvent, ConsentGrantedEvent, SessionFailedEvent,
    PhotoSourceOpenedEvent, PhotoSourceCancelledEvent, PhotoSourceFailedEvent,
    PhotoAcceptedEvent, PhotoRejectedEvent, PhotoFailedEvent,
    HeightStepShownEvent, HeightSetEvent, HeightFailedEvent,
    VariantSelectionShownEvent, SizesEvaluatedEvent, VariantChangedEvent,
    TryOnStartedEvent, TryOnRefusedEvent, TryOnFailedEvent, TryOnResultShownEvent,
    CartItemAddRequestedEvent, CartItemAddedEvent, OrderPlacedEvent,
  }

  /**
   * A visit: every event of one opening of the widget, with the visit's `id` and `age`. Or events
   * that belong to no visit, without `id` and `age`.
   */
  model VisitMessage {
    /**
     * UUID v4 created when the widget opens and kept in memory only. Send every message of the
     * visit with it. A new opening gets a new `id`. Never put it in a cookie or browser storage,
     * and never send it to the try-on API.
     */
    @format("uuid")
    id?: string;

    /**
     * Whole seconds since the visit started, when this message is sent. Required with `id`, at
     * least the highest `at`. A visit older than four hours is no longer sent.
     */
    age?: AnalyticsVisitSeconds;

    /**
     * With `id`: every event of the visit so far, in the order they happened, starting with
     * `view-opened` at 0, each with `at`. Every message sends the whole visit again; events with
     * the same `id` are deduplicated. No event `id` appears twice in one message.
     *
     * A message holds at most 256 events and 64 KiB. 64 KiB is the most a browser sends in a
     * request made while the page closes (`keepalive`), so a larger message would never arrive.
     * The page stops adding events to a visit when either limit is reached, with one exception: a
     * full visit still takes its `view-closed`. The page keeps room for it within both limits.
     *
     * Without `id`: events without `at`, only `entrypoint-shown`, `experiment-assigned`,
     * `cart-item-added` and `order-placed`.
     */
    @minItems(1) @maxItems(256)
    events: VisitEvent[];
  }

  model VisitMessageError {
    @statusCode status: 400 | 401 | 403 | 413 | 415 | 502 | 503;
    @header contentType: "application/problem+json";
    @body body: AnalyticsEventProblem;
  }

  @tag("analytics")
  interface Analytics {
    @post
    @route("/v2/events")
    @operationId("sendAnalyticsEvent")
    @summary("Send an analytics event")
    @doc("""
      Send storefront and try-on events with the same X-Client-Api-Key used by the business API.
      Omit shopper credentials, cookies and browser context. An event ID identifies one occurrence.

      See [Analytics](/analytics) for integration guidance and the event catalogue.
      """)
    sendAnalyticsEvent(
      @header("X-Client-Api-Key") clientApiKey: string,
      @body body: AnalyticsEventRequest,
    ): { @statusCode _: 204; } | AnalyticsEventError;

    @post
    @route("/events")
    @operationId("sendVisit")
    @summary("Send a visit")
    @doc("""
      Send the events of one opening of the try-on widget as one visit, with the same
      X-Client-Api-Key used by the business API. Send the message when the widget closes and
      whenever the page is hidden, each time with all events so far. Events with the same `id` are
      deduplicated. Send events that belong to no visit without the visit's `id`.

      Omit shopper credentials, cookies and browser context. A message that holds an unknown
      event or field is refused as a whole.
      """)
    sendVisit(
      @header("X-Client-Api-Key") clientApiKey: string,
      @doc("The client API version your integration was built against.")
      @header("X-Api-Version")
      apiVersion?: string,
      @body body: VisitMessage,
    ): { @statusCode _: 204; } | VisitMessageError;
  }
}
