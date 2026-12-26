#include <moonbit.h>

/* Native Bytes and FixedArray[Byte] share the byte-array ABI. Transfer the
 * owned reference back unchanged. Only immutable SharedStorage may hold it. */
MOONBIT_FFI_EXPORT moonbit_bytes_t bufferutils_share_bytes(moonbit_bytes_t bytes) {
  return bytes;
}
