import "@typespec/http";
import "@typespec/openapi";

using TypeSpec.Http;
using TypeSpec.OpenAPI;

// The API serves this version only and refuses every other `X-Api-Version`, also from installed
// SDKs. Before a new date, the API must be able to serve both.
@service(#{ title: "studio vaai Server API" })
@OpenAPI.info(#{
  version: "2026-12-11",
})
@server("https://api.studio-vaai.com", "Live")
@doc("""
  Create sessions for your shoppers, upload their photos, evaluate sizes and generate
  virtual try-ons from your servers. Authenticate every request except the health check
  with your shop's secret key as `Authorization: Bearer sv_secret_live_…`. Never send the
  secret key to a browser or an app: hand the signed upload and image URLs to the
  shopper's device instead, so photos never pass through your servers.
  """)
@useAuth(BearerAuth)
namespace StudioVaaiServer {
  // Opens the description of everything announced but not final; `x-coming-soon` marks the same
  // things for tools.
  const comingSoon = "**Coming soon:** this will still change, so don't build on it yet.";

  /** Error body for failed requests (`application/problem+json`). Branch on `kind` (and `reason` where present), never on the text. */
  @error
  model ProblemDetails {
    @doc("Identifies the problem. Stable; branch on it.")
    kind: string;

    @doc("A short English summary for developers and logs.")
    title: string;

    @doc("An English explanation of this occurrence for developers and logs.")
    detail?: string;
  }

  @doc("Prevents caching of every response, errors included.")
  model NoStoreResponseHeaders {
    @header("Cache-Control") cacheControl: "no-store";
  }

  @doc("The request was refused. `kind` says why. The schema lists every `kind` this status can have.")
  model ProblemResponse<Status extends int32, Problem extends ProblemDetails>
    extends NoStoreResponseHeaders {
    @statusCode _: Status;
    @header("Content-Type") contentType: "application/problem+json";
    @body problem: Problem;
  }

  // One model per problem, so an operation lists exactly the problems it can answer.

  @error
  @doc("The request is malformed: a field is missing or has the wrong type, the JSON, a header or a parameter can't be read, or the API has no operation with this method and path. `detail` says which.")
  model InvalidRequestProblem extends ProblemDetails {
    kind: "invalid-request";
  }

  @error
  @doc("The API does not support the version in `X-Api-Version`. `detail` names the one it does.")
  model UnsupportedApiVersionProblem extends ProblemDetails {
    kind: "unsupported-api-version";
  }

  @error
  @doc("`sessionId` is not a session id.")
  model InvalidSessionIdProblem extends ProblemDetails {
    kind: "invalid-session-id";
  }

  @error
  @doc("A product id is malformed.")
  model InvalidProductIdProblem extends ProblemDetails {
    kind: "invalid-product-id";
  }

  @error
  @doc("`bodyId` is not a body id.")
  model InvalidBodyIdProblem extends ProblemDetails {
    kind: "invalid-body-id";
  }

  @error
  @doc("`bodyRevisionId` is not a body revision id.")
  model InvalidBodyRevisionIdProblem extends ProblemDetails {
    kind: "invalid-body-revision-id";
  }

  @error
  @doc("Your shop has no such session.")
  model SessionNotFoundProblem extends ProblemDetails {
    kind: "session-not-found";
  }

  @error
  @doc("Your shop has no such product, or it can't be tried on.")
  model ProductNotFoundProblem extends ProblemDetails {
    kind: "product-not-found";
  }

  @error
  @doc("Your shop has no such body, or the body has no such revision. Also once the data of the body's session was deleted.")
  model BodyNotFoundProblem extends ProblemDetails {
    kind: "body-not-found";
  }

  @error
  @doc("The secret key is missing, malformed, unknown or revoked.")
  model SecretKeyProblem extends ProblemDetails {
    kind: "secret-key-required" | "secret-key-malformed" | "secret-key-invalid";
  }

  @doc("Send your shop's secret key as `Authorization: Bearer sv_secret_live_…`. A revoked key is `secret-key-invalid`.")
  model SecretKeyUnauthorizedResponse
    extends ProblemResponse<401, SecretKeyProblem> {
    @header("WWW-Authenticate") wwwAuthenticate: "Bearer";
  }

  @error
  @doc("The session ended: it was deleted, or not used for 60 minutes. Its bodies and try-ons can't be used any more. Create a new session, with the shopper's consent again.")
  model SessionExpiredProblem extends ProblemDetails {
    kind: "session-expired";
  }

  @doc("The session this request names, directly or through its body or try-on, has ended.")
  model SessionExpiredResponse is ProblemResponse<410, SessionExpiredProblem>;

  @error
  @doc("Too many requests for this secret key, or too many without a valid one from this IP address. Retry after the number of seconds in `Retry-After`.")
  model RateLimitedProblem extends ProblemDetails {
    kind: "rate-limited";
  }

  @doc("Too many requests for this secret key, or too many without a valid one from this IP address.")
  model RateLimitedResponse extends ProblemResponse<429, RateLimitedProblem> {
    @doc("Seconds to wait before retrying.")
    @header("Retry-After")
    retryAfter: int32;
  }

  @error
  @doc("The request failed because of an internal failure. It may be retried.")
  model InternalServerErrorProblem extends ProblemDetails {
    kind: "internal-server-error";
  }

  @doc("An internal failure prevented the request from being completed.")
  model InternalServerErrorResponse
    is ProblemResponse<500, InternalServerErrorProblem>;

  @error
  @doc("The service is temporarily unavailable. Retry later.")
  model ServiceUnavailableProblem extends ProblemDetails {
    kind: "service-unavailable";
  }

  @doc("The service is temporarily unavailable.")
  model ServiceUnavailableResponse
    is ProblemResponse<503, ServiceUnavailableProblem>;

  /** Optional API compatibility version. */
  model ApiVersionHeader {
    @doc("The API version your integration was built against. A version the API does not support is refused as `unsupported-api-version`. Without the header, the current version applies.")
    @example("2026-12-11")
    @header("X-Api-Version")
    apiVersion?: string;
  }

  /**
   * The errors every authenticated operation can return. A request is refused with
   * `service-unavailable` when its secret key's rate limit cannot be checked.
   */
  alias AuthenticatedProblemResponses =
    | ProblemResponse<400, InvalidRequestProblem>
    | ProblemResponse<400, UnsupportedApiVersionProblem>
    | SecretKeyUnauthorizedResponse
    | RateLimitedResponse
    | InternalServerErrorResponse
    | ServiceUnavailableResponse;
}
