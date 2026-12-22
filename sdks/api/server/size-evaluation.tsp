import "./core.tsp";

using TypeSpec.Http;
using TypeSpec.OpenAPI;

namespace StudioVaaiServer {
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

  @doc("Judge a product's sizes for a shopper's body before a try-on.")
  @tag("try-ons")
  interface SizeEvaluations {
    @get
    @route("/products/{productId}/size-evaluation")
    @operationId("getSizeEvaluation")
    @summary("Evaluate a product's sizes")
    @doc("Tells for each size the shop sells whether it can be tried on, by the rule `createTryOn` refuses sizes with before it renders. An evaluation is a use of the session: it moves the session's end to 60 minutes later. Coming soon: `include=recommendation` adds the size that fits best.")
    getSizeEvaluation(
      ...ApiVersionHeader,
      @path productId: string,

      @doc("The body to judge.")
      @query
      bodyId: string,

      @doc("The body revision to judge, from `createBody` or `setBodyHeight`.")
      @query
      bodyRevisionId: string,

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
      | ProblemResponse<400, InvalidBodyIdProblem>
      | ProblemResponse<400, InvalidBodyRevisionIdProblem>
      | ProblemResponse<400, InvalidProductIdProblem>
      | ProblemResponse<404, BodyNotFoundProblem>
      | ProblemResponse<404, ProductNotFoundProblem>
      | SessionExpiredResponse
      | AuthenticatedProblemResponses;
  }
}
