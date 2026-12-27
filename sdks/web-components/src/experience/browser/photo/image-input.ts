import type { ImageInput } from "./types.js";

/** View an {@link ImageInput} as a `Blob` (no copy). */
export function imageInputToBlob(image: ImageInput): Blob {
  if (image.type === "blob") {
    return image.blob;
  }
  return image.file;
}
