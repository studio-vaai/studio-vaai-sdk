function jpegBytes(width: number, height: number): Uint8Array {
  const bytes = new Uint8Array([
    255, 216, 255, 192, 0, 17, 8, 0, 0, 0, 0, 3, 1, 17, 0, 2, 17, 0, 3, 17, 0, 255, 217,
  ]);
  const view = new DataView(bytes.buffer);
  view.setUint16(7, height);
  view.setUint16(9, width);
  return bytes;
}

export function jpeg(width: number, height: number): Blob {
  return new Blob([jpegBytes(width, height)], { type: "image/jpeg" });
}
/** The same JPEG with a 35 mm equivalent focal length in its Exif data. */
export function jpegWithFocalLength(width: number, height: number, focalLength: number): Blob {
  const tiff = new DataView(new ArrayBuffer(44));
  const entry = (offset: number, tag: number, type: number, value: number) => {
    tiff.setUint16(offset, tag, true);
    tiff.setUint16(offset + 2, type, true);
    tiff.setUint32(offset + 4, 1, true);
    tiff.setUint32(offset + 8, value, true);
  };
  tiff.setUint16(0, 18761, true); // "II": little-endian.
  tiff.setUint16(2, 42, true);
  tiff.setUint32(4, 8, true);
  tiff.setUint16(8, 1, true);
  entry(10, 34665, 4, 26); // Where the Exif block starts.
  tiff.setUint16(26, 1, true);
  entry(28, 41989, 3, focalLength); // FocalLengthIn35mmFilm.
  const exif = [...new TextEncoder().encode("Exif\0\0"), ...new Uint8Array(tiff.buffer)];
  const segment = new Uint8Array([255, 225, 0, exif.length + 2, ...exif]);
  const plain = jpegBytes(width, height);
  return new Blob([plain.slice(0, 2), segment, plain.slice(2)], { type: "image/jpeg" });
}
function box(type: string, payload: Uint8Array): Uint8Array {
  const result = new Uint8Array(8 + payload.length);
  new DataView(result.buffer).setUint32(0, result.length);
  result.set(new TextEncoder().encode(type), 4);
  result.set(payload, 8);
  return result;
}
export function heif(width = 4032, height = 3024): Blob {
  const size = new Uint8Array(12);
  const view = new DataView(size.buffer);
  view.setUint32(4, width);
  view.setUint32(8, height);
  const props = box("iprp", box("ipco", box("ispe", size)));
  const meta = new Uint8Array(props.length + 4);
  meta.set(props, 4);
  return new Blob(
    [
      box("ftyp", new TextEncoder().encode("heic\0\0\0\0heic")),
      box("meta", meta),
      box("mdat", new Uint8Array(1)),
    ],
    { type: "image/heic" },
  );
}
