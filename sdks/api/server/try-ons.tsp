import "./core.tsp";

using TypeSpec.Http;
using TypeSpec.OpenAPI;

namespace StudioVaaiServer {
  @doc("The body revision and variant to render.")
  model CreateTryOnBody {
    bodyId: string;

    @doc("The body revision to render, from `createBody` or `setBodyHeight`.")
    bodyRevisionId: string;

    productId: string;

    @doc("`id` of one of the product's variants.")
    variantId: string;
  }

  @doc("Coming soon: how a size or one of its measurements fits. For a length, small means short and loose means long.")
  @extension("x-coming-soon", true)
  enum FitOutlook {
    tooSmall: "too_small",
    runsTight: "runs_tight",
    ideal: "ideal",
    runsLoose: "runs_loose",
    tooLoose: "too_loose",
  }

  @doc("Coming soon: what of the garment a fit check is about.")
  @extension("x-coming-soon", true)
  enum FitDimension {
    chest,
    waist,
    hip,
    bottom,
    totalLength: "total_length",
    sleeveLength: "sleeve_length",
    shoulderWidth: "shoulder_width",
    inseam,
    other,
  }

  @doc("Coming soon: how one measurement fits.")
  @extension("x-coming-soon", true)
  model FitCheck {
    @doc("What is measured. Several checks may share a dimension; show the worst.")
    dimension: FitDimension;

    fit: FitOutlook;
  }

  @doc("Coming soon: where to place a fit annotation in the try-on image. Coordinates run from 0 to 1 across the whole image, x rightwards and y downwards.")
  @extension("x-coming-soon", true)
  model FitAnchor {
    @doc("The `dimension` of the fit checks it belongs to.")
    dimension: FitDimension;

    @doc("Which side a paired annotation is on. Absent for a central one.")
    side?: "left" | "right";

    x: float64;
    y: float64;
  }

  @doc("Coming soon: one horizontal band of the person's outline in the try-on image, garment included. Coordinates run from 0 to 1 across the whole image.")
  @extension("x-coming-soon", true)
  model SubjectBand {
    top: float64;
    bottom: float64;
    left: float64;
    right: float64;
  }

  @doc("Coming soon: how the size fits the shopper, and where to show it in the image.")
  @extension("x-coming-soon", true)
  model FitAnalysis {
    @doc("How the size fits overall.")
    fit: FitOutlook;

    @doc("0 to 100: how close the size comes to the way the garment is meant to fit.")
    fitMatch: int32;

    @doc("How each measurement fits.")
    fitChecks: FitCheck[];

    @doc("Where to place fit annotations. Empty when there are none.")
    fitAnchors: FitAnchor[];

    @doc("The person's outline, top to bottom, so annotations can be placed beside it. Bands without the person are left out.")
    subjectBands: SubjectBand[];
  }

  @doc("A finished try-on.")
  model TryOn {
    tryOnId: string;
    status: "completed";

    @doc("The variant tried on. Absent once that variant was retired.")
    variantId?: string;

    @doc("Signed URL of the try-on image, fine to send to the shopper's device. Get the try-on again for a fresh URL.")
    imageUrl: string;

    @doc("${comingSoon} How the size fits the shopper. Only with `include=fitAnalysis`, and absent when the fit could not be judged.")
    @extension("x-coming-soon", true)
    fitAnalysis?: FitAnalysis;
  }

  @error
  @doc("The size was refused for this body: `getSizeEvaluation` reports it as refused, or rendering found it too large. Offer `alternative`.")
  model TryOnSizeRejectedProblem extends ProblemDetails {
    kind: "try-on-size-rejected";

    @doc("The refused try-on. `getTryOn` returns this same refusal.")
    tryOnId: string;

    @doc("The variant requested. Absent once that variant was retired.")
    variantId?: string;

    verdict: "too_small" | "too_large";

    @doc("A size your shop sells to try instead, in your shop's ids. Absent when there is none in that direction.")
    alternative?: Record<string>;
  }

  @error
  @doc("The `Idempotency-Key` belongs to a try-on of another body, revision, product or variant. Use the same key only to retry the same request, and a new one for a new request.")
  model IdempotencyKeyMismatchProblem extends ProblemDetails {
    kind: "idempotency-key-mismatch";
  }

  @error
  @doc("`variantId` is not a variant id.")
  model InvalidVariantIdProblem extends ProblemDetails {
    kind: "invalid-variant-id";
  }

  @error
  @doc("`tryOnId` is not a try-on id.")
  model InvalidTryOnIdProblem extends ProblemDetails {
    kind: "invalid-try-on-id";
  }

  @error
  @doc("The `Idempotency-Key` is not 1 to 255 printable ASCII characters.")
  model InvalidIdempotencyKeyProblem extends ProblemDetails {
    kind: "invalid-idempotency-key";
  }

  @error
  @doc("The product has no such variant.")
  model VariantNotFoundProblem extends ProblemDetails {
    kind: "variant-not-found";
  }

  @error
  @doc("Your shop has no such try-on.")
  model TryOnNotFoundProblem extends ProblemDetails {
    kind: "try-on-not-found";
  }

  @doc("Render try-ons and read them again.")
  @tag("try-ons")
  interface TryOns {
    @post
    @route("/try-ons")
    @operationId("createTryOn")
    @summary("Create a try-on")
    @doc("Render a body revision in a variant. Waits until the image is ready: 201 with the image, or 422 when the size is refused. Send an `Idempotency-Key` so a retry after a lost response can't create, and bill, a second try-on. Coming soon: `include=fitAnalysis` adds how the size fits.")
    createTryOn(
      ...ApiVersionHeader,

      @doc("Makes the request safe to retry: 1 to 255 printable ASCII characters, unique per try-on, such as a UUID. A repeat with the same key and request answers with the try-on the key already names, 201 or 422 as the first time, without rendering or billing again; while it still renders, the repeat waits and may answer 503, to be retried. The key of a failed try-on can be used again. Keys belong to the session and live as long as its try-ons.")
      @header("Idempotency-Key")
      idempotencyKey?: string,

      @doc("${comingSoon} Extra fields to return: `fitAnalysis` adds how the size fits.")
      @extension("x-coming-soon", true)
      @query
      include?: "fitAnalysis",

      @body body: CreateTryOnBody,
    ):
      | {
          ...NoStoreResponseHeaders;
          @statusCode _: 201;
          @body tryOn: TryOn;
        }
      | ProblemResponse<400, InvalidBodyIdProblem>
      | ProblemResponse<400, InvalidBodyRevisionIdProblem>
      | ProblemResponse<400, InvalidProductIdProblem>
      | ProblemResponse<400, InvalidVariantIdProblem>
      | ProblemResponse<400, InvalidIdempotencyKeyProblem>
      | ProblemResponse<404, BodyNotFoundProblem>
      | ProblemResponse<404, ProductNotFoundProblem>
      | ProblemResponse<404, VariantNotFoundProblem>
      | ProblemResponse<409, IdempotencyKeyMismatchProblem>
      | SessionExpiredResponse
      | ProblemResponse<422, TryOnSizeRejectedProblem>
      | AuthenticatedProblemResponses;

    @get
    @route("/try-ons/{tryOnId}")
    @operationId("getTryOn")
    @summary("Get a try-on")
    @doc("Read a try-on again, with a fresh image URL: 200 with the image, or the same 422 its creation answered. Coming soon: `include=fitAnalysis` adds how the size fits.")
    getTryOn(
      ...ApiVersionHeader,
      @path tryOnId: string,

      @doc("${comingSoon} Extra fields to return: `fitAnalysis` adds how the size fits.")
      @extension("x-coming-soon", true)
      @query
      include?: "fitAnalysis",
    ):
      | {
          ...NoStoreResponseHeaders;
          @statusCode _: 200;
          @body tryOn: TryOn;
        }
      | ProblemResponse<400, InvalidTryOnIdProblem>
      | ProblemResponse<404, TryOnNotFoundProblem>
      | SessionExpiredResponse
      | ProblemResponse<422, TryOnSizeRejectedProblem>
      | AuthenticatedProblemResponses;
  }
}
