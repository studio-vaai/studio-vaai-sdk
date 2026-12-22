import "./core.tsp";

using TypeSpec.Http;
using TypeSpec.OpenAPI;

namespace StudioVaaiServer {
  @doc("The shopper's consent to process their photo and body measurements.")
  model CreateSessionBody {
    @doc("The shopper explicitly consented to processing their photo and body measurements. Must be `true`: create no session without it.")
    dataProcessingConsent: true;

    @doc("Which of our consent texts the shopper agreed to: the hash our docs show for its version and language.")
    consentHash: string;

    @doc("The shopper objected to analytics visits. Then studio vaai records no visit for this session: none of its own steps, and none of the events the shop sends for it, also after the session ended. studio vaai counts per shop and day how many sessions were created and how many of them carried an objection; the count holds nothing about a single session. Leave it out or send `false` when the shopper didn't object.")
    analyticsObjection?: boolean;
  }

  @doc("One shopper's session with your shop: the owner of their photos, bodies and try-ons. Photos and bodies are deleted at the latest 90 minutes after the session's last use, try-ons 60 days after they were made.")
  model Session {
    @doc("Identifies the session in later requests. It is not a credential. A session ends after 60 minutes without use.")
    sessionId: string;

    @doc("When the session ends unless it is used again (UTC). Creating a body, setting a height, evaluating a product's sizes and creating a try-on move it to 60 minutes later.")
    expiresAt: utcDateTime;
  }

  @error
  @doc("`dataProcessingConsent` is not `true`. Create a session only once the shopper consented.")
  model ConsentRequiredProblem extends ProblemDetails {
    kind: "consent-required";
  }

  @error
  @doc("`consentHash` names none of the consent texts in our docs. Show the current texts and send their hash.")
  model InvalidConsentHashProblem extends ProblemDetails {
    kind: "invalid-consent-hash";
  }

  @doc("Create a session once the shopper consented, check whether it is still active, and end it.")
  @tag("sessions")
  interface Sessions {
    @post
    @route("/sessions")
    @operationId("createSession")
    @summary("Create a session")
    @doc("Create a session after the shopper consented to processing their photo and body measurements.")
    createSession(...ApiVersionHeader, @body body: CreateSessionBody):
      | {
          ...NoStoreResponseHeaders;
          @statusCode _: 201;
          @body session: Session;
        }
      | ProblemResponse<400, ConsentRequiredProblem>
      | ProblemResponse<400, InvalidConsentHashProblem>
      | AuthenticatedProblemResponses;

    @get
    @route("/sessions/{sessionId}")
    @operationId("getSession")
    @summary("Get a session")
    @doc("Check whether a session is still active, and until when. Reading doesn't extend it.")
    getSession(...ApiVersionHeader, @path sessionId: string):
      | {
          ...NoStoreResponseHeaders;
          @statusCode _: 200;
          @body session: Session;
        }
      | ProblemResponse<400, InvalidSessionIdProblem>
      | ProblemResponse<404, SessionNotFoundProblem>
      | SessionExpiredResponse
      | AuthenticatedProblemResponses;

    @delete
    @route("/sessions/{sessionId}")
    @operationId("deleteSession")
    @summary("End a session")
    @doc("End a session now. Its photos and bodies are deleted within minutes, its try-ons 60 days after they were made. Ending a session that already ended succeeds too.")
    deleteSession(...ApiVersionHeader, @path sessionId: string):
      | {
          ...NoStoreResponseHeaders;
          @statusCode _: 204;
        }
      | ProblemResponse<400, InvalidSessionIdProblem>
      | ProblemResponse<404, SessionNotFoundProblem>
      | AuthenticatedProblemResponses;
  }
}
