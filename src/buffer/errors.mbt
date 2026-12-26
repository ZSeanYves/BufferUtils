///|
/// Errors raised by in-memory buffer operations.
#derive(Eq, @debug.Debug)
pub suberror BufferError {
  InvalidRange(String)
  Underflow(Int32, Int32)
  CapacityOverflow(Int32, Int32)
  InvalidUtf8
}
