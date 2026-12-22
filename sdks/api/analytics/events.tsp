import "@typespec/openapi";

using TypeSpec.OpenAPI;

// The analytics event list, shared by the client API's visits and the server API's events. Each
// event that can sit in a visit takes its timing as a template parameter: the client API's
// visits carry `at`, the server API's events don't. `@friendlyName` keeps every type's own name
// in each contract that uses it.
namespace StudioVaaiAnalyticsEvents {
  @friendlyName("CatalogKey")
  @minLength(1) @maxLength(64) @pattern("^[A-Za-z0-9][A-Za-z0-9_.:-]*$") scalar CatalogKey extends string;

  /**
   * Text of 1 to 64 characters, without control characters such as line breaks or tabs. An entry
   * point's label, a size and a length are the shop's own text, such as `product page`, `M`,
   * `36/38` or `One Size`. `product-id` is the product's ID: the `productId` the client API and
   * the server API name the product by.
   */
  @friendlyName("AnalyticsShopValue")
  @minLength(1) @maxLength(64) @pattern("^[^\\u0000-\\u001F\\u007F-\\u009F]+$")
  scalar AnalyticsShopValue extends string;

  /** `camera` or `library`: a photo from the device's photo library. */
  @friendlyName("AnalyticsPhotoSource")
  union AnalyticsPhotoSource { "camera", "library" }

  /** `error`: it broke. `timeout`: no answer in time. `unknown-outcome`: the request was sent, but whether it worked is not known. */
  @friendlyName("AnalyticsFailureReason")
  union AnalyticsFailureReason { "error", "timeout", "unknown-outcome" }

  /** The rule that refused a try-on. Today there is one, the fit gate. */
  @friendlyName("AnalyticsRefusalReason")
  union AnalyticsRefusalReason { "fit-gate" }

  /** The screen that was showing. */
  @friendlyName("AnalyticsViewStep")
  union AnalyticsViewStep { "intro", "photo", "height", "variant-selection", "try-on" }

  /** The event's own ID. */
  @friendlyName("AnalyticsEventId")
  model AnalyticsEventId {
    /**
     * UUID v4 created in memory when the event happens and kept with the event. Every message
     * that holds the event sends the same `id`; events with the same `id` are deduplicated. Never
     * store it on the device.
     */
    @format("uuid")
    id: string;
  }

  /** A variant: its ID with its size, and its length where the product has one. */
  @friendlyName("AnalyticsVariant")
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
  @friendlyName("AnalyticsProductSize")
  model AnalyticsProductSize {
    /** The product's ID: the `productId` the client API and the server API name the product by. */
    `product-id`: AnalyticsShopValue;
    size: AnalyticsShopValue;
    length?: AnalyticsShopValue;
  }

  /** The try-on button appears on a product page. */
  @extension("x-event-group", "Storefront")
  @extension("x-event-scope", "standalone")
  model EntrypointShownEvent {
    name: "entrypoint-shown";
    ...AnalyticsEventId;
    data: {
      /** The product's ID: the `productId` the client API and the server API name the product by. */
      `product-id`: AnalyticsShopValue;
      entry: AnalyticsShopValue;
    };
  }

  /** The shop puts the shopper into an A/B group. */
  @extension("x-event-group", "Storefront")
  @extension("x-event-scope", "standalone")
  model ExperimentAssignedEvent {
    name: "experiment-assigned";
    ...AnalyticsEventId;
    data: { experiment: "try-on-enabled"; variant: "enabled" | "disabled"; };
  }

  /** The widget opens. Starts the visit, at 0. */
  @extension("x-event-group", "Storefront")
  @extension("x-event-scope", "visit")
  model ViewOpenedEvent<Timing extends {}> {
    name: "view-opened";
    ...AnalyticsEventId;
    ...Timing;
    data: {
      /** The product's ID: the `productId` the client API and the server API name the product by. */
      `product-id`: AnalyticsShopValue;
      entry?: AnalyticsShopValue;
    };
  }

  /** The widget closes. */
  @extension("x-event-group", "Storefront")
  @extension("x-event-scope", "visit")
  model ViewClosedEvent<Timing extends {}> {
    name: "view-closed";
    ...AnalyticsEventId;
    ...Timing;
    data: { step: AnalyticsViewStep; };
  }

  /** The intro screen appears. */
  @extension("x-event-group", "Intro and session")
  @extension("x-event-scope", "visit")
  model IntroShownEvent<Timing extends {}> {
    name: "intro-shown";
    ...AnalyticsEventId;
    ...Timing;
  }

  /** The shopper gives consent and the session is created. */
  @extension("x-event-group", "Intro and session")
  @extension("x-event-scope", "visit")
  model ConsentGrantedEvent<Timing extends {}> {
    name: "consent-granted";
    ...AnalyticsEventId;
    ...Timing;
  }

  /** The session could not be created. */
  @extension("x-event-group", "Intro and session")
  @extension("x-event-scope", "visit")
  model SessionFailedEvent<Timing extends {}> {
    name: "session-failed";
    ...AnalyticsEventId;
    ...Timing;
    data: { reason: AnalyticsFailureReason; };
  }

  /** The shopper chooses the camera or the photo library. */
  @extension("x-event-group", "Photo")
  @extension("x-event-scope", "visit")
  model PhotoSourceOpenedEvent<Timing extends {}> {
    name: "photo-source-opened";
    ...AnalyticsEventId;
    ...Timing;
    data: { source: AnalyticsPhotoSource; };
  }

  /** The camera or the photo library is left without a photo. */
  @extension("x-event-group", "Photo")
  @extension("x-event-scope", "visit")
  model PhotoSourceCancelledEvent<Timing extends {}> {
    name: "photo-source-cancelled";
    ...AnalyticsEventId;
    ...Timing;
    data: { source: AnalyticsPhotoSource; };
  }

  /** The camera or the photo library did not work, for example without permission. */
  @extension("x-event-group", "Photo")
  @extension("x-event-scope", "visit")
  model PhotoSourceFailedEvent<Timing extends {}> {
    name: "photo-source-failed";
    ...AnalyticsEventId;
    ...Timing;
    data: { source: AnalyticsPhotoSource; reason: AnalyticsFailureReason; };
  }

  /** The shopper hands the photo over, and our check of it begins. Sent again for each new attempt. */
  @extension("x-event-group", "Photo")
  @extension("x-event-scope", "visit")
  model PhotoSubmittedEvent<Timing extends {}> {
    name: "photo-submitted";
    ...AnalyticsEventId;
    ...Timing;
    data: { source: AnalyticsPhotoSource; };
  }

  /** The photo passed our checks. */
  @extension("x-event-group", "Photo")
  @extension("x-event-scope", "visit")
  model PhotoAcceptedEvent<Timing extends {}> {
    name: "photo-accepted";
    ...AnalyticsEventId;
    ...Timing;
    data?: { source?: AnalyticsPhotoSource; };
  }

  /** The photo did not pass our checks. */
  @extension("x-event-group", "Photo")
  @extension("x-event-scope", "visit")
  model PhotoRejectedEvent<Timing extends {}> {
    name: "photo-rejected";
    ...AnalyticsEventId;
    ...Timing;
    data?: { source?: AnalyticsPhotoSource; };
  }

  /** The photo check broke. There is no answer about the photo. */
  @extension("x-event-group", "Photo")
  @extension("x-event-scope", "visit")
  model PhotoFailedEvent<Timing extends {}> {
    name: "photo-failed";
    ...AnalyticsEventId;
    ...Timing;
    data: { reason: AnalyticsFailureReason; };
  }

  /** The height screen appears. */
  @extension("x-event-group", "Height")
  @extension("x-event-scope", "visit")
  model HeightStepShownEvent<Timing extends {}> {
    name: "height-step-shown";
    ...AnalyticsEventId;
    ...Timing;
  }

  /** The height was applied. The event never holds the height. */
  @extension("x-event-group", "Height")
  @extension("x-event-scope", "visit")
  model HeightSetEvent<Timing extends {}> {
    name: "height-set";
    ...AnalyticsEventId;
    ...Timing;
  }

  /** The height could not be saved. */
  @extension("x-event-group", "Height")
  @extension("x-event-scope", "visit")
  model HeightFailedEvent<Timing extends {}> {
    name: "height-failed";
    ...AnalyticsEventId;
    ...Timing;
    data: { reason: AnalyticsFailureReason; };
  }

  /** The screen for size and colour appears. */
  @extension("x-event-group", "Selection and sizes")
  @extension("x-event-scope", "visit")
  model VariantSelectionShownEvent<Timing extends {}> {
    name: "variant-selection-shown";
    ...AnalyticsEventId;
    ...Timing;
  }

  /** The size evaluation arrives. Sizes are the shop's own size values. */
  @extension("x-event-group", "Selection and sizes")
  @extension("x-event-scope", "visit")
  model SizesEvaluatedEvent<Timing extends {}> {
    name: "sizes-evaluated";
    ...AnalyticsEventId;
    ...Timing;
    data: {
      /** The product evaluated: its ID, the `productId` the client API and the server API name the product by. */
      `product-id`: AnalyticsShopValue;
      /** The size that fits best, when the evaluation names one. */
      `recommended-size`?: AnalyticsShopValue;
      /** The sizes our rules refuse to try on. Empty when none is refused. */
      `refused-sizes`: AnalyticsShopValue[];
      /** `true` when no size can be tried on. */
      `no-suitable-size`?: boolean;
    };
  }

  /** The shopper picks another variant. */
  @extension("x-event-group", "Selection and sizes")
  @extension("x-event-scope", "visit")
  model VariantChangedEvent<Timing extends {}> {
    name: "variant-changed";
    ...AnalyticsEventId;
    ...Timing;
    data: AnalyticsVariant;
  }

  /** A new try-on begins. A repeated request does not count. */
  @extension("x-event-group", "Try-on")
  @extension("x-event-scope", "visit")
  model TryOnStartedEvent<Timing extends {}> {
    name: "try-on-started";
    ...AnalyticsEventId;
    ...Timing;
    data: { ...AnalyticsVariant; origin?: "shopper" | "automatic"; };
  }

  /** Our rules refuse the try-on. */
  @extension("x-event-group", "Try-on")
  @extension("x-event-scope", "visit")
  model TryOnRefusedEvent<Timing extends {}> {
    name: "try-on-refused";
    ...AnalyticsEventId;
    ...Timing;
    data: { ...AnalyticsVariant; reason: AnalyticsRefusalReason; };
  }

  /** The try-on broke. There is no answer about the size. */
  @extension("x-event-group", "Try-on")
  @extension("x-event-scope", "visit")
  model TryOnFailedEvent<Timing extends {}> {
    name: "try-on-failed";
    ...AnalyticsEventId;
    ...Timing;
    data: { ...AnalyticsVariant; reason: AnalyticsFailureReason; };
  }

  /** The shopper sees the finished image. */
  @extension("x-event-group", "Try-on")
  @extension("x-event-scope", "visit")
  model TryOnResultShownEvent<Timing extends {}> {
    name: "try-on-result-shown";
    ...AnalyticsEventId;
    ...Timing;
    data: AnalyticsVariant;
  }

  /** The cart button in the widget is clicked. */
  @extension("x-event-group", "Cart and order")
  @extension("x-event-scope", "visit")
  model CartItemAddRequestedEvent<Timing extends {}> {
    name: "cart-item-add-requested";
    ...AnalyticsEventId;
    ...Timing;
    data: AnalyticsVariant;
  }

  /**
   * The shop's cart confirms the item. `product-id` is the product's `productId`, as the client API
   * and the server API name it. Use the visit while its page is still open.
   */
  @extension("x-event-group", "Cart and order")
  @extension("x-event-scope", "either")
  model CartItemAddedEvent<Timing extends {}> {
    name: "cart-item-added";
    ...AnalyticsEventId;
    ...Timing;
    data: AnalyticsProductSize;
  }

  /**
   * The shop confirms the order. Send one event per ordered product and size. `product-id` is the
   * product's `productId`, as the client API and the server API name it. Use the visit while its
   * page is still open.
   */
  @extension("x-event-group", "Cart and order")
  @extension("x-event-scope", "either")
  model OrderPlacedEvent<Timing extends {}> {
    name: "order-placed";
    ...AnalyticsEventId;
    ...Timing;
    data: AnalyticsProductSize;
  }

  /**
   * An SDK timing: which work the shopper waits for, and which of the SDK's thresholds it passed.
   * `slow`: still running after 10 s for a photo, 30 s for a try-on. `deadline`: given up after
   * 90 s for a photo, 120 s for a try-on.
   */
  @friendlyName("AnalyticsOperationTiming")
  model AnalyticsOperationTiming {
    work: "photo" | "try-on";
    threshold: "slow" | "deadline";
  }

  // Client API only: the SDK's own timer, which no server sends.
  /**
   * A photo or a try-on passed one of the SDK's time thresholds while the shopper waited. The
   * SDK sends it once, alone, when its timer fires.
   */
  @extension("x-event-group", "Timing")
  @extension("x-event-scope", "standalone")
  model OperationTimingEvent {
    name: "operation-timing";
    ...AnalyticsEventId;
    data: AnalyticsOperationTiming;
  }
}
