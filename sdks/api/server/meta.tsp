import "./core.tsp";

using TypeSpec.Http;
using TypeSpec.OpenAPI;

namespace StudioVaaiServer {
  @doc("The API is available to accept requests.")
  model HealthStatus {
    status: "healthy";
  }

  @route("/health")
  @tag("meta")
  @useAuth(NoAuth)
  interface Meta {
    @get
    @operationId("getHealth")
    @summary("Check API availability")
    @doc("Returns 200 when the API accepts requests and 503 when it doesn't. Needs no secret key.")
    getHealth():
      | {
          ...NoStoreResponseHeaders;
          @statusCode _: 200;
          @body health: HealthStatus;
        }
      | ServiceUnavailableResponse;
  }
}
