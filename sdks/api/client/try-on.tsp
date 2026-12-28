import "./core.tsp";

using TypeSpec.Http;
using TypeSpec.OpenAPI;

namespace StudioVaai {
  // Size recommendations and try-on results

  @error
  @doc("Some request fields are missing, invalid, or conflicting.")
  model TryOnBadRequestProblem extends ProblemDetails {
    kind:
      | CommonBadRequestProblemKind
      | BodyIdBadRequestProblemKind
      | ProductIdBadRequestProblemKind
      | "invalid-try-on-id"
      | "invalid-variant-id"
      | "invalid-idempotency-key";
  }

  @error
  @doc("The body, product, variant, or try-on is not available in the current session or shop. Resources outside that scope are also reported as not found.")
  model TryOnNotFoundProblem extends ProblemDetails {
    kind:
      | BodyNotFoundProblemKind
      | ProductNotFoundProblemKind
      | "variant-not-found"
      | "try-on-not-found";
  }

  @error
  @doc("A size recommendation could not be calculated for this product and body.")
  model SizeRecommendationUnavailableProblem extends ProblemDetails {
    kind: "recommendation-unavailable";
  }

  @doc("Some request fields are missing, invalid, or conflicting.")
  model TryOnBadRequestResponse
    is NoStoreProblemResponse<400, TryOnBadRequestProblem>;

  @doc("The requested body, product, variant, or try-on was not found.")
  model TryOnNotFoundResponse
    is NoStoreProblemResponse<404, TryOnNotFoundProblem>;

  @doc("No size recommendation is available for this product and body.")
  model SizeRecommendationUnavailableResponse
    is NoStoreProblemResponse<400, SizeRecommendationUnavailableProblem>;

  @error
  @doc("The `Idempotency-Key` already names a try-on of a different request: another body, body revision, product or variant. Send a new key for a new request.")
  model TryOnIdempotencyConflictProblem extends ProblemDetails {
    kind: "idempotency-key-reused";
  }

  @doc("The `Idempotency-Key` was already used for a different try-on request.")
  model TryOnIdempotencyConflictResponse
    is NoStoreProblemResponse<409, TryOnIdempotencyConflictProblem>;

  @doc("The requested garment size was rejected. Use `reason` to choose a localized message.")
  model TryOnSizeRejectedResponse
    is NoStoreProblemResponse<422, TryOnGarmentTooSmall | TryOnGarmentTooLarge>;

  @doc("Coming soon: how one girth or length of the garment fits the shopper, with the measurements it was judged by and the resulting fit category.")
  @extension("x-coming-soon", true)
  model FitCheck {
    @doc("Stable key of what is measured: `ease.<zone>` for a girth (zones `chest`, `underbust`, `waist`, `mid_hip`, `hip`, `thigh`, `knee`, `calf`), or `cuff`, `hem`, `shoulder_seam`, `crotch_vertical_ease`, `band_position` or `torso_length`.")
    pointId: string;

    @doc("English name of the measurement, such as `Chest`, `High hip`, `Sleeve` or `Rise`. It is not the size chart's column label.")
    label: string;

    @doc("Body measurement identifier for display and icon mapping: `chest` | `waist` | `hip` | `bottom` | `total_length` | `sleeve_length` | `shoulder_width` | `inseam` | `other`.")
    dimension: string;

    @doc("For a girth (`ease.*`), the garment's approximate girth in millimetres, less the room for clothes worn under it, such as a shirt under a jacket. For a length, where the garment ends or sits, as a signed distance in millimetres from the body point it is judged against: positive past that point or, for `band_position`, above it.")
    garmentMm: float64;

    @doc("For a girth, the shopper's girth at that zone, in millimetres. For a length, the value of `garmentMm` from which `easeMm` is counted, often `0`; it is not a body measurement.")
    bodyMm: float64;

    @doc("`garmentMm` minus `bodyMm`, in millimetres. For a girth, negative means the garment is smaller than the body with the clothes worn under it. The intended range of a length can lie on one side of `0`, so use `fit` to tell whether the length is right.")
    easeMm: float64;

    @doc("Distance from the intended fit, normalized by the fit tolerance. For a girth, `0` is the intended fit, and `-1` and `1` mark the boundaries of the intended range. For a length this need not hold, so use `fit` instead.")
    easeNorm: float64;

    @doc("Always `0`.")
    idealShiftNorm: float64;

    @doc("Estimated error of `easeMm`, in the same units as `easeNorm`.")
    intentSigmaNorm: float64;

    @doc("Fit category: `too_small` | `runs_tight` | `ideal` | `runs_loose` | `too_loose`. For a length, small and tight mean short, and loose means long; for `band_position`, they mean low and high.")
    fit: string;

    @doc("English explanation of this measurement. Use `fit` to provide your own localized text.")
    sentence: string;
  }

  @doc("Coming soon: one size of the ranking and how it fits.")
  @extension("x-coming-soon", true)
  model SizeRecommendation {
    @doc("This size on every axis it is sold by, in your shop's own ids (for example `{ size: \"M\" }`, or `{ size: \"32\", style: \"32\" }` for waist × length). Colorway is not part of a size.")
    foreignIds: Record<string>;

    @doc("1-based rank; `1` is the best fit.")
    rank: int32;

    @doc("Human-readable rationale, e.g. `\"Chest fits with +32 cm ease — as designed\"`.")
    rationale: string;

    @doc("Fit category for this size: `too_small` | `runs_tight` | `ideal` | `runs_loose` | `too_loose`.")
    fit: string;

    @doc("Fit-match score from 0 to 100. Higher values indicate a closer match to the product's intended fit.")
    fitMatch: int32;

    @doc("One check for each girth and length the fit judged for this size, not in size-chart order. Empty when the size was refused before its fit was read.")
    fitChecks: FitCheck[];

    @doc("Present when a try-on in this size would be rejected as `too_small` or `too_large`. Use this to mark unavailable try-on sizes before submitting a request.")
    gate?: "too_small" | "too_large";
  }

  @doc("Coming soon: size recommendations for a body and product. Includes the best available size and a ranked breakdown of every size whose fit was judged.")
  @extension("x-coming-soon", true)
  model RecommendedSize {
    @doc("The body revision used to compute this recommendation.")
    bodyRevisionId?: string;
    @doc("Best available size for the shopper, in your shop's own ids. Absent when no size is eligible for try-on; show a no-suitable-size state instead of selecting a size automatically.")
    recommendedForeignIds?: Record<string>;

    @doc("Every size your shop sells whose fit was judged, ranked best first. Never empty: without such a size, the request fails with `recommendation-unavailable`. For products with multiple variant axes, each entry describes one published combination.")
    recommendations: SizeRecommendation[];
  }

  @doc("Whether one size can be tried on, and where to go instead.")
  model SizeVerdict {
    @doc("The size in your shop's ids, one per axis it is sold by, such as `{ size: \"M\" }` or `{ size: \"32\", length: \"30\" }`. Colorway is not part of a size.")
    size: Record<string>;

    @doc("`allowed`: the size can be tried on; only rarely does `createTryOn` still find while rendering that it is too large. `too_small` and `too_large`: `createTryOn` refuses it with `try-on-size-rejected`, so mark the size before the shopper picks it. Missing fit data never refuses a size.")
    verdict: "allowed" | "too_small" | "too_large";

    @doc("For a refused size: the nearest size in the right direction (larger for `too_small`, smaller for `too_large`) whose verdict in this response is `allowed`, keeping every other axis. Absent when your shop sells none, and for allowed sizes.")
    alternative?: Record<string>;
  }

  @doc("Coming soon: the size that fits the shopper best.")
  @extension("x-coming-soon", true)
  model SizeEvaluationRecommendation {
    @doc("`unavailable` when the product has no fit data for this body or no size is allowed.")
    status: "available" | "unavailable";

    @doc("The best size, one whose verdict is `allowed`. Present when `status` is `available`.")
    recommended?: Record<string>;
  }

  @doc("Every size your shop sells of a product, judged for one body revision.")
  model SizeEvaluation {
    @doc("Every size your shop sells, smallest first.")
    sizes: SizeVerdict[];

    @doc("${comingSoon} The size that fits the shopper best. Only with `include=recommendation`.")
    @extension("x-coming-soon", true)
    recommendation?: SizeEvaluationRecommendation;
  }

  @doc("The variant to try on.")
  model CreateTryOnBody {
    @doc("Pin the exact body revision to render. Omit to use the current revision.")
    bodyRevisionId?: string;

    @doc("`id` of one of the product's `ProductDetails.variants`. An unknown id returns `variant-not-found`.")
    variantId: string;
  }

  @doc("Presentation settings for the try-on image.")
  model TryOnScene {
    @doc("Lowercase `#RRGGBB` hex.")
    overlayColor: string;
  }

  @doc("Position of a fit annotation in the try-on image. Coordinates range from 0 to 1 relative to the complete image, with x increasing rightwards and y increasing downwards.")
  model FitAnchor {
    @doc("Body-dimension slug matching `FitCheck.dimension`: `chest` | `waist` | `sleeve_length` | `total_length`.")
    dimension: string;

    @doc("Side of a paired annotation (`left` or `right`). Omitted for central annotations. Choose the better-positioned side when both are available.")
    side?: string;

    @doc("Normalized x in the output image (0 = left edge, 1 = right edge).")
    x: float64;

    @doc("Normalized y in the output image (0 = top edge, 1 = bottom edge).")
    y: float64;
  }

  @doc("One horizontal band of the person's outline in the try-on image, garment included. Coordinates range from 0 to 1 relative to the complete image.")
  model SubjectBand {
    @doc("Normalized top edge of the band.")
    top: float64;

    @doc("Normalized bottom edge of the band.")
    bottom: float64;

    @doc("Normalized x of the person's leftmost point within the band.")
    left: float64;

    @doc("Normalized x of the person's rightmost point within the band.")
    right: float64;
  }

  model TryOnSuccess {
    @doc("The body revision rendered by this request, returned when creating a try-on.")
    bodyRevisionId?: string;
    tryOnId: string;
    status: "completed";

    @doc("The variant that was tried on. Absent when that variant has since been retired.")
    variantId?: string;

    imageUrl: string;
    scene: TryOnScene;

    @doc("Optional positions for fit annotations in the try-on image. Omitted when no annotations are available.")
    fitAnchors?: FitAnchor[];

    @doc("Optional outline of the person in the try-on image, as horizontal bands from top to bottom. Bands without the person are omitted. Place fit annotations in the free space beside these bands so they do not cover the person.")
    subjectBands?: SubjectBand[];
  }

  @error
  @doc("The requested garment size was rejected for this body. Choose another size using the supplied reason and suggested alternative.")
  model TryOnSizeRejectionProblem extends ProblemDetails {
    kind: "try-on-size-rejected";

    @doc("Identifier of the rejected try-on.")
    tryOnId: string;

    @doc("The variant that was requested. Absent when that variant has since been retired.")
    variantId?: string;

    @doc("Alternative size to try, in your shop's own ids: one your shop sells. Colorway is not part of a size. Absent when your shop sells no size in that direction.")
    recommendedForeignIds?: Record<string>;
  }

  @error
  @doc("The selected size is too small for this body. Choose another size.")
  model TryOnGarmentTooSmall extends TryOnSizeRejectionProblem {
    @doc("The garment is too small. Use this code to choose a localized message.")
    reason: "garment_too_small";
  }

  @error
  @doc("The selected size is too large for this body. Choose another size.")
  model TryOnGarmentTooLarge extends TryOnSizeRejectionProblem {
    @doc("The garment is too large. Use this code to choose a localized message.")
    reason: "garment_too_large";
  }

  @doc("Evaluate sizes, create try-ons, and retrieve their results. All operations require a client API key and a session. Every success and error response includes Cache-Control: no-store. Errors use application/problem+json.")
  @tag("try-on")
  interface TryOn {
    @get
    @route("/products/{productId}/size-evaluation")
    @operationId("getSizeEvaluation")
    @summary("Evaluate a product's sizes")
    @doc("Tells for each size the shop sells whether it can be tried on, by the rule `createTryOn` refuses sizes with before it renders. An evaluation is a use of the session: it moves the session's end to 60 minutes later. Coming soon: `include=recommendation` adds the size that fits best.")
    getSizeEvaluation(
      ...ApiVersionHeader,
      ...ClientApiKeyHeader,
      @path productId: string,

      @doc("The body to judge. Must belong to the current session.")
      @query
      bodyId: string,

      @doc("The body revision to judge, from `setBodyHeight` with `returnRevision` or from `listBodies`. Omit to use the current revision.")
      @query
      bodyRevisionId?: string,

      @doc("${comingSoon} Extra fields to return: `recommendation` adds the size that fits best.")
      @extension("x-coming-soon", true)
      @query
      include?: "recommendation",
    ):
      | {
          ...NoStoreResponseHeaders;
          @statusCode _: 200;
          @body evaluation: SizeEvaluation;
        }
      | TryOnBadRequestResponse
      | SessionUnauthorizedResponse
      | SessionForbiddenResponse
      | TryOnNotFoundResponse
      | NoStoreInternalServerErrorResponse
      | NotAdmittedResponses;

    @get
    @route("/products/{productId}/recommended-size")
    @operationId("getRecommendedSize")
    @summary("Get size recommendations")
    @extension("x-internal", true)
    @doc("For the studio vaai SDKs only. Use `getSizeEvaluation` instead. Returns ranked size recommendations for a product and a body whose height has been set. If no size is eligible for try-on, `recommendedForeignIds` is absent; the ranked breakdown remains available.")
    getRecommendedSize(
      ...ApiVersionHeader,
      ...ClientApiKeyHeader,
      @path productId: string,

      @doc("Body to use for the recommendation. Must belong to the current session.")
      @query
      bodyId: string,
      @doc("Pin the exact body revision to score. Omit to use the current revision.")
      @query
      bodyRevisionId?: string,
    ):
      | {
          ...NoStoreResponseHeaders;
          @statusCode _: 200;
          @body result: RecommendedSize;
        }
      | TryOnBadRequestResponse
      | SizeRecommendationUnavailableResponse
      | SessionUnauthorizedResponse
      | SessionForbiddenResponse
      | TryOnNotFoundResponse
      | NoStoreInternalServerErrorResponse
      | NotAdmittedResponses;

    @post
    @route("/products/{productId}/try-on")
    @operationId("createTryOn")
    @summary("Create a try-on")
    @doc("Render a body in a variant. Waits until the image is ready: 201 with the image, or 422 when the size is refused. Send an `Idempotency-Key` so a retry after a lost response can't create, and bill, a second try-on.")
    createTryOn(
      ...ApiVersionHeader,
      ...ClientApiKeyHeader,
      @path productId: string,

      @doc("Makes the request safe to retry: 1 to 255 printable ASCII characters, unique per try-on request, such as a UUID. A repeat with the same key and the same body, body revision, product and variant answers with the try-on the key already names, as 201 or 422 like the first answer, without rendering or billing another; while that try-on is still rendering, after waiting it returns 503 and can be retried. The key of a try-on that failed can be used again. Reusing the key for a different request returns 409. Keys are scoped to the session's shopper and shop and kept as long as the try-on (at most 60 days).")
      @header("Idempotency-Key")
      idempotencyKey?: string,

      @doc("Body to use for the try-on. Must belong to the current session.")
      @query
      bodyId: string,

      @body body: CreateTryOnBody,
    ):
      | {
          ...NoStoreResponseHeaders;
          @statusCode _: 201;
          @body result: TryOnSuccess;
        }
      | TryOnBadRequestResponse
      | SessionUnauthorizedResponse
      | SessionForbiddenResponse
      | TryOnNotFoundResponse
      | TryOnIdempotencyConflictResponse
      | TryOnSizeRejectedResponse
      | NoStoreInternalServerErrorResponse
      | NotAdmittedResponses;

    @get
    @route("/try-ons/{tryOnId}")
    @operationId("getTryOn")
    @summary("Get a try-on")
    @doc("Read a try-on again, with a fresh image URL: 200 with the image, or the same 422 its creation answered.")
    getTryOn(
      ...ApiVersionHeader,
      ...ClientApiKeyHeader,
      @path tryOnId: string,
    ):
      | {
          ...NoStoreResponseHeaders;
          @statusCode _: 200;
          @body result: TryOnSuccess;
        }
      | TryOnBadRequestResponse
      | SessionUnauthorizedResponse
      | SessionForbiddenResponse
      | TryOnNotFoundResponse
      | TryOnSizeRejectedResponse
      | NoStoreInternalServerErrorResponse
      | NotAdmittedResponses;
  }
}
