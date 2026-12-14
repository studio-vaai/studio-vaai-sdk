import "./core.tsp";

using TypeSpec.Http;
using TypeSpec.OpenAPI;

namespace StudioVaaiServer {
  @doc("Details of the photo the shopper's device will upload.")
  model PrepareBodyUploadBody {
    @doc("MIME type of the photo, for example `image/jpeg`.")
    @example("image/jpeg")
    contentType: string;

    @doc("Exact size of the photo in bytes. The device must upload these same bytes without re-encoding them.")
    @minValue(1)
    @maxValue(52428800)
    @example(1024000)
    byteSize: int64;

    @doc("The photo's file name, if known.")
    fileName?: string;
  }

  @doc("An HTTP header the upload must send.")
  model UploadHeader {
    name: string;
    value: string;
  }

  @doc("Where the shopper's device uploads the photo. Hand these to the device, so the photo never passes through your servers.")
  model BodyUpload {
    @doc("Signed URL the device sends the photo's bytes to, with `method` and `requiredHeaders`.")
    uploadUrl: string;

    @doc("HTTP method of the upload.")
    method: "PUT";

    @doc("Headers the upload must send, exactly as given.")
    requiredHeaders: UploadHeader[];

    @doc("Names this upload. Pass it unchanged to `createBody` once the device has uploaded the photo.")
    stagingKey: string;

    @doc("When `uploadUrl` expires (UTC).")
    expiresAt: utcDateTime;
  }

  @doc("""
    Dimensions and optional EXIF values of the original photo. Send them when the
    device resized the photo before uploading it; otherwise the API reads what is
    embedded in the upload.
    """)
  model ImageMetadata {
    @doc("Width of the original photo in pixels, before resizing.")
    @minValue(1)
    originalWidth: int32;

    @doc("Height of the original photo in pixels, before resizing.")
    @minValue(1)
    originalHeight: int32;

    @doc("Width of the uploaded photo in pixels. Send it together with `uploadedHeight` when resizing; otherwise omit both.")
    @minValue(1)
    @maxValue(16384)
    uploadedWidth?: int32;

    @doc("Height of the uploaded photo in pixels. Send it together with `uploadedWidth` when resizing; otherwise omit both.")
    @minValue(1)
    @maxValue(16384)
    uploadedHeight?: int32;

    @doc("Camera focal length in millimetres (`EXIF FocalLength`).")
    focalLengthMm?: float32;

    @doc("35 mm equivalent focal length in millimetres (`EXIF FocalLengthIn35mmFilm`).")
    focalLength35mm?: float32;

    @doc("Horizontal focal-plane resolution (`EXIF FocalPlaneXResolution`), in pixels per `focalPlaneResolutionUnit`.")
    focalPlaneXResolution?: float32;

    @doc("Vertical focal-plane resolution (`EXIF FocalPlaneYResolution`), in pixels per `focalPlaneResolutionUnit`.")
    focalPlaneYResolution?: float32;

    @doc("Unit of the focal-plane resolutions: `2` for inches, `3` for centimetres (`EXIF FocalPlaneResolutionUnit`).")
    focalPlaneResolutionUnit?: int32;
  }

  @doc("Prepares a try-on of a product in the background, so the next try-on of it is faster.")
  model TryOnPrewarm {
    @doc("One of your products, the one the shopper will most likely try on next.")
    productId: string;
  }

  @doc("The shopper's height, applied to a body.")
  model HeightCalibration {
    @doc("The shopper's height in centimetres, from 140 to 220.")
    @minValue(140)
    @maxValue(220)
    @example(173)
    heightCm: float32;

    @doc("A product to prepare a try-on of while the height is applied. The request doesn't wait for it.")
    prewarm?: TryOnPrewarm;
  }

  @doc("Creates a body from an uploaded photo. The photo must be a still JPEG, PNG, WebP, HEIC/HEIF or JPEG XL image of at most 16,384 pixels per edge and 64,000,000 pixels in total.")
  model CreateBodyBody {
    @doc("`stagingKey` from `prepareBodyUpload`.")
    stagingKey: string;

    @doc("MIME type of the uploaded photo, as sent to `prepareBodyUpload`.")
    mimeType: string;

    imageMetadata?: ImageMetadata;

    @doc("The shopper's height, if already known. If it can't be set, the request fails with `height-calibration-failed`, which names the created body: set the height on it with `setBodyHeight`, without a new photo.")
    calibration?: HeightCalibration;
  }

  @doc("A shopper's body, made from one photo.")
  model Body {
    @doc("Identifies the body in later requests.")
    bodyId: string;

    @doc("When the body was created (UTC).")
    createdAt: utcDateTime;

    @doc("Height estimated from the photo, in centimetres.")
    estimatedHeightCm: float32;

    @doc("The height last set, in centimetres. Absent until a height is set.")
    userProvidedHeightCm?: float32;

    @doc("The body's current revision. Absent until a height is set; size evaluations and try-ons need one.")
    bodyRevisionId?: string;

    @doc("Signed URL of the shopper's cut-out from the photo (JPEG XL with transparency around the person), fine to send to the device. Empty once it was deleted with the session's data. List the bodies again for a fresh URL after `sourceImageUrlExpiresAt`.")
    sourceImageUrl: string;

    @doc("When `sourceImageUrl` expires (UTC).")
    sourceImageUrlExpiresAt: utcDateTime;
  }

  @doc("The session's bodies.")
  model BodyList {
    @doc("Every body of the session, newest first. Each response signs the image URLs again.")
    bodies: Body[];
  }

  @doc("The body revision a height produced.")
  model BodyRevision {
    @doc("Pass it to `getSizeEvaluation` and `createTryOn` to use exactly this height.")
    bodyRevisionId: string;
  }

  @doc("Reasons a photo can't make a body.")
  union BodyValidationReason {
    noHumanDetected: "no_human_detected",
    humanOccluded: "human_occluded",
    humanNotStanding: "human_not_standing",
    humanTooSmall: "human_too_small",
    inappropriateClothing: "inappropriate_clothing",
    multiplePeople: "multiple_people",
    feetNotVisible: "feet_not_visible",
  }

  @error
  @doc("The uploaded file is not a JPEG, PNG, WebP, HEIC/HEIF or JPEG XL image. No body was created. Ask the shopper for a photo in one of these formats.")
  model UnsupportedFileTypeProblem extends ProblemDetails {
    kind: "unsupported-file-type";
  }

  @doc("""
    Reasons a file of a supported type can't be used: `multiple_images` for an
    animation or a file that holds several images, `too_many_pixels` for an
    image of more than 16,384 pixels per edge or 64,000,000 pixels in total,
    `too_large` for a file of more than 50 MiB, `unreadable` for a file that is
    empty, damaged or can't be read for another reason.
    """)
  union UnusableFileReason {
    multipleImages: "multiple_images",
    tooManyPixels: "too_many_pixels",
    tooLarge: "too_large",
    unreadable: "unreadable",
  }

  @error
  @doc("The uploaded file has a supported type but can't be used, as `reason` says. No body was created. Ask the shopper for another photo.")
  model UnusableFileProblem extends ProblemDetails {
    kind: "unusable-file";
    reason: UnusableFileReason;
  }

  @error
  @doc("The photo was rejected and no body was created. Ask the shopper for another photo, explaining `reason`.")
  model BodyValidationFailedProblem extends ProblemDetails {
    kind: "body-validation-failed";
    reason: BodyValidationReason;
  }

  @error
  @doc("The photo could not be turned into a body, for no reason the shopper can fix. Ask for another photo.")
  model BodyUnusableProblem extends ProblemDetails {
    kind: "body-unusable";
  }

  @error
  @doc("The height could not be set. The body exists and is unchanged: set a height on it with `setBodyHeight`.")
  model HeightCalibrationFailedProblem extends ProblemDetails {
    kind: "height-calibration-failed";

    @doc("The body the height was meant for.")
    bodyId: string;
  }

  @error
  @doc("`contentType` is not an image type.")
  model InvalidContentTypeProblem extends ProblemDetails {
    kind: "invalid-content-type";
  }

  @error
  @doc("`stagingKey` is not one `prepareBodyUpload` returned.")
  model InvalidStagingKeyProblem extends ProblemDetails {
    kind: "invalid-staging-key";
  }

  @error
  @doc("Only one of `uploadedWidth` and `uploadedHeight` is sent in `imageMetadata`.")
  model InvalidImageMetadataProblem extends ProblemDetails {
    kind: "invalid-image-metadata";
  }

  @error
  @doc("The session has no upload with this `stagingKey`: the device hasn't uploaded the photo, or it was already used.")
  model UploadNotFoundProblem extends ProblemDetails {
    kind: "upload-not-found";
  }

  @doc("Create a shopper's bodies from photos their device uploads, list them, and set their height.")
  @tag("bodies")
  interface Bodies {
    @post
    @route("/sessions/{sessionId}/bodies/upload-urls")
    @operationId("prepareBodyUpload")
    @summary("Prepare a photo upload")
    @doc("Get a signed URL to upload a photo to. Upload the photo's bytes with the returned `method` and `requiredHeaders`, then pass `stagingKey` to `createBody`. The shopper's device can upload it directly.")
    prepareBodyUpload(
      ...ApiVersionHeader,
      @path sessionId: string,
      @body body: PrepareBodyUploadBody,
    ):
      | {
          ...NoStoreResponseHeaders;
          @statusCode _: 200;
          @body upload: BodyUpload;
        }
      | ProblemResponse<400, InvalidSessionIdProblem>
      | ProblemResponse<400, InvalidContentTypeProblem>
      | ProblemResponse<404, SessionNotFoundProblem>
      | SessionExpiredResponse
      | AuthenticatedProblemResponses;

    @post
    @route("/sessions/{sessionId}/bodies")
    @operationId("createBody")
    @summary("Create a body")
    @doc("Create a body from an uploaded photo, and set the shopper's height if `calibration` is sent. Waits until the photo is processed.")
    createBody(
      ...ApiVersionHeader,
      @path sessionId: string,
      @body body: CreateBodyBody,
    ):
      | {
          ...NoStoreResponseHeaders;
          @statusCode _: 201;
          @body created: Body;
        }
      | ProblemResponse<400, InvalidSessionIdProblem>
      | ProblemResponse<400, InvalidStagingKeyProblem>
      | ProblemResponse<400, InvalidImageMetadataProblem>
      | ProblemResponse<400, InvalidProductIdProblem>
      | ProblemResponse<404, SessionNotFoundProblem>
      | ProblemResponse<404, UploadNotFoundProblem>
      | ProblemResponse<404, ProductNotFoundProblem>
      | SessionExpiredResponse
      | ProblemResponse<422, UnsupportedFileTypeProblem>
      | ProblemResponse<422, UnusableFileProblem>
      | ProblemResponse<422, BodyValidationFailedProblem>
      | ProblemResponse<422, BodyUnusableProblem>
      | ProblemResponse<422, HeightCalibrationFailedProblem>
      | AuthenticatedProblemResponses;

    @get
    @route("/sessions/{sessionId}/bodies")
    @operationId("listBodies")
    @summary("List bodies")
    @doc("List the session's bodies with fresh image URLs. Listing doesn't extend the session.")
    listBodies(...ApiVersionHeader, @path sessionId: string):
      | {
          ...NoStoreResponseHeaders;
          @statusCode _: 200;
          @body list: BodyList;
        }
      | ProblemResponse<400, InvalidSessionIdProblem>
      | ProblemResponse<404, SessionNotFoundProblem>
      | SessionExpiredResponse
      | AuthenticatedProblemResponses;

    @patch
    @route("/bodies/{bodyId}/height")
    @operationId("setBodyHeight")
    @summary("Set a body's height")
    @doc("Set or change the shopper's height on a body. Returns the revision it produced.")
    setBodyHeight(
      ...ApiVersionHeader,
      @path bodyId: string,
      @body calibration: HeightCalibration,
    ):
      | {
          ...NoStoreResponseHeaders;
          @statusCode _: 200;
          @body revision: BodyRevision;
        }
      | ProblemResponse<400, InvalidBodyIdProblem>
      | ProblemResponse<400, InvalidProductIdProblem>
      | ProblemResponse<404, BodyNotFoundProblem>
      | ProblemResponse<404, ProductNotFoundProblem>
      | SessionExpiredResponse
      | ProblemResponse<422, HeightCalibrationFailedProblem>
      | AuthenticatedProblemResponses;
  }
}
