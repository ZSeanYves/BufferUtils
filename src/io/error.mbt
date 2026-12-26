///|
/// Portable failure categories. For OS diagnostics keep the raw code as well.
#derive(Eq, @debug.Debug)
pub(all) enum IoErrorKind {
  InvalidInput
  InvalidData
  NotFound
  AlreadyExists
  PermissionDenied
  WouldBlock
  TimedOut
  ConnectionReset
  ConnectionRefused
  BrokenPipe
  NotConnected
  AddressInUse
  AddressNotAvailable
  UnexpectedEof
  WriteZero
  Interrupted
  Closed
  NotSeekable
  StorageFull
  OutOfMemory
  Unsupported
  Backend
  ContractViolation
}

///|
/// Progress counts bytes committed to the next layer. A buffered write can
/// succeed before the data reaches the operating system.
#derive(Eq, @debug.Debug)
pub(all) struct IoFailure {
  kind : IoErrorKind
  operation : String
  context : String
  path : String
  raw_code : Int32
  progress : Int64
  message : String
}

///|
#derive(Eq, @debug.Debug)
pub suberror IoError {
  Io(IoFailure)
}

///|
pub fn io_error(
  kind : IoErrorKind,
  operation : String,
  context~ : String = "",
  path~ : String = "",
  raw_code~ : Int32 = 0,
  progress~ : Int64 = 0L,
  message~ : String = "",
) -> IoError {
  Io({ kind, operation, context, path, raw_code, progress, message, })
}

///|
pub fn IoError::details(self : IoError) -> IoFailure {
  let Io(failure) = self
  failure
}

///|
pub fn IoError::kind(self : IoError) -> IoErrorKind {
  self.details().kind
}

///|
pub fn IoError::operation(self : IoError) -> String {
  self.details().operation
}

///|
pub fn IoError::context(self : IoError) -> String {
  self.details().context
}

///|
pub fn IoError::path(self : IoError) -> String {
  self.details().path
}

///|
pub fn IoError::raw_code(self : IoError) -> Int32 {
  self.details().raw_code
}

///|
pub fn IoError::progress(self : IoError) -> Int64 {
  self.details().progress
}

///|
pub fn IoError::message(self : IoError) -> String {
  self.details().message
}

///|
pub fn IoError::is_interrupted(self : IoError) -> Bool {
  self.kind() == Interrupted
}

///|
pub fn IoError::add_progress(self : IoError, completed : Int64) -> IoError {
  let failure = self.details()
  let before = failure.progress.max(0L)
  let progress = before + completed.max(0L).min(0x7fffffffffffffffL - before)
  Io({ ..failure, progress, })
}

///|
/// The failed call belongs to an inner stream. For example, draining old
/// data to make room accepts zero bytes from the new write.
pub fn IoError::with_progress(self : IoError, progress : Int64) -> IoError {
  Io({ ..self.details(), progress, })
}

///|
/// Check (offset, length) without ever adding untrusted indices.
pub fn check_range(
  size : Int32,
  offset : Int32,
  length : Int32,
  operation : String,
) -> Unit raise IoError {
  guard size >= 0 && offset >= 0 && length >= 0 && offset <= size - length else {
    raise io_error(InvalidInput, operation, message="byte range outside buffer")
  }
}

///|
/// Validate a single backend result before moving any cursor.
pub fn checked_count(
  count : Int32,
  requested : Int32,
  operation : String,
  progress~ : Int64 = 0L,
) -> Int32 raise IoError {
  guard count >= 0 && count <= requested else {
    raise io_error(
      ContractViolation,
      operation,
      progress~,
      message="invalid transfer count",
    )
  }
  count
}

///|
/// One primitive read/write either returns a count or fails without progress.
/// Only a clean interruption can be replayed.
pub fn IoError::retry_or_raise(
  self : IoError,
  done : Int64,
) -> Unit raise IoError {
  if self.progress() != 0L {
    raise io_error(
      ContractViolation,
      self.operation(),
      progress=done,
      message="failed transfer reported progress",
    )
  }
  if !self.is_interrupted() {
    raise self.with_progress(done)
  }
}
