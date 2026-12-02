/** Uint8Array / ArrayBufferLike 与 ArrayBuffer 之间的显式转换（ArkTS 不做结构化兼容）。 */
export class Bytes {
  static toArrayBuffer(view: Uint8Array): ArrayBuffer {
    const buffer = new ArrayBuffer(view.byteLength);
    new Uint8Array(buffer).set(view);
    return buffer;
  }

  static copyOf(data: ArrayBuffer, start: number, length: number): ArrayBuffer {
    const buffer = new ArrayBuffer(length);
    new Uint8Array(buffer).set(new Uint8Array(data, start, length));
    return buffer;
  }

  static concat(left: Uint8Array, right: Uint8Array): Uint8Array {
    if (left.length === 0) {
      return right;
    }
    if (right.length === 0) {
      return left;
    }
    const result = new Uint8Array(left.length + right.length);
    result.set(left, 0);
    result.set(right, left.length);
    return result;
  }
}
