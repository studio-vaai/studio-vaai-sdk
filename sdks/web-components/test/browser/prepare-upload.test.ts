import { beforeAll, afterEach, describe, expect, it, vi } from "vitest";

import { prepareImageForUpload } from "../../src/experience/browser/photo/prepare-upload.js";
import { initializeTestUi } from "../ui-fixture.js";
import { jpegWithFocalLength } from "./helpers/image-fixtures.js";

/** Header-only JPEG; actual pixel decoding is stubbed. */
function headerImage(width = 5712, height = 4284) {
  return { type: "blob" as const, blob: jpegWithFocalLength(width, height, 26) };
}

/**
 * Stub the browser decode/canvas globals so the downscale path runs in Node:
 * `createImageBitmap` yields a fake bitmap of the given size, and the canvas
 * `toBlob` re-encode emits a tiny placeholder JPEG blob.
 */
function stubDomDownscale(bitmapWidth: number, bitmapHeight: number) {
  vi.stubGlobal("createImageBitmap", async () => ({
    width: bitmapWidth,
    height: bitmapHeight,
    close: vi.fn<() => void>(),
  }));
  const toBlob = vi.fn<
    (onEncoded: (blob: Blob | null) => void, type: string, quality: number) => void
  >((onEncoded) => {
    onEncoded(new Blob([new Uint8Array(8)], { type: "image/jpeg" }));
  });
  vi.stubGlobal("document", {
    createElement: () => ({
      width: 0,
      height: 0,
      getContext: () => ({ drawImage: vi.fn<() => void>() }),
      toBlob,
    }),
  });
  return toBlob;
}

describe("prepareImageForUpload (browser downscale)", () => {
  beforeAll(initializeTestUi);

  afterEach(() => {
    vi.unstubAllGlobals();
  });

  it("attaches the downscaled upload dimensions to the camera metadata", async () => {
    // Long edge 5712 > 2600 cap → downscale to 2600x1950.
    const encode = stubDomDownscale(5712, 4284);
    const image = headerImage();
    const prepared = await prepareImageForUpload(image);
    expect(prepared.image).not.toBe(image);
    expect(encode).toHaveBeenCalledExactlyOnceWith(expect.any(Function), "image/jpeg", 0.9);
    expect(prepared.imageMetadata?.focalLength35mm).toBe(26);
    expect(prepared.imageMetadata?.originalWidth).toBe(5712);
    expect(prepared.imageMetadata?.originalHeight).toBe(4284);
    expect(prepared.imageMetadata?.uploadedWidth).toBe(2600);
    expect(prepared.imageMetadata?.uploadedHeight).toBe(1950);
  });

  it("reports the decoded dimensions when no downscale is needed", async () => {
    stubDomDownscale(2000, 1500);
    const image = headerImage();
    const prepared = await prepareImageForUpload(image);
    // Already under the cap: the original bytes are uploaded unchanged...
    expect(prepared.image).toBe(image);
    // ...and the decoded dims still ride along (they describe the upload).
    expect(prepared.imageMetadata?.uploadedWidth).toBe(2000);
    expect(prepared.imageMetadata?.uploadedHeight).toBe(1500);
  });
});
