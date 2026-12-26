///|
/// Portable categories for synchronous I/O failures.
#derive(Eq, @debug.Debug)
pub(all) enum IoErrorKind {
  InvalidInput
  InvalidData
  NotFound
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
/// Structured context retained for retry and diagnosis.
///
/// `kind` is portable; `raw_code` is backend-specific. `progress` reports
/// bytes committed before the failure and the remaining fields describe the
/// failed operation.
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
/// Errors raised by the synchronous I/O traits.
#derive(Eq, @debug.Debug)
pub suberror IoError {
  Io(IoFailure)
}

///|
/// Construct a structured I/O error.
pub fn io_error(
  kind : IoErrorKind,
  operation : String,
  context~ : String = "",
  path~ : String = "",
  raw_code~ : Int32 = 0,
  progress~ : Int64 = 0L,
  message~ : String = "",
) -> IoError {
  IoError::Io({ kind, operation, context, path, raw_code, progress, message, })
}

///|
/// Return the partial progress reported by an error.
pub fn IoError::progress(self : IoError) -> Int64 {
  match self {
    Io(failure) => failure.progress
  }
}

///|
/// Return the portable error category.
pub fn IoError::kind(self : IoError) -> IoErrorKind {
  match self {
    Io(failure) => failure.kind
  }
}

///|
pub fn IoError::operation(self : IoError) -> String {
  match self {
    Io(failure) => failure.operation
  }
}

///|
pub fn IoError::context(self : IoError) -> String {
  match self {
    Io(failure) => failure.context
  }
}

///|
pub fn IoError::path(self : IoError) -> String {
  match self {
    Io(failure) => failure.path
  }
}

///|
pub fn IoError::raw_code(self : IoError) -> Int32 {
  match self {
    Io(failure) => failure.raw_code
  }
}

///|
pub fn IoError::message(self : IoError) -> String {
  match self {
    Io(failure) => failure.message
  }
}

///|
pub fn IoError::is_interrupted(self : IoError) -> Bool {
  self.kind() == Interrupted
}

///|
/// Add progress completed by an outer operation before this error occurred.
pub fn IoError::add_progress(self : IoError, completed : Int64) -> IoError {
  match self {
    Io(failure) => {
      let progress = if failure.progress > 0L &&
        completed > 9223372036854775807L - failure.progress {
        9223372036854775807L
      } else {
        completed + failure.progress
      }
      IoError::Io({ ..failure, progress, })
    }
  }
}

///|
/// Retry only a zero-progress interruption. Replaying committed bytes would
/// duplicate output or skip input.
fn retry_interrupted(error : IoError, completed : Int32) -> Unit raise IoError {
  if !error.is_interrupted() {
    raise error.add_progress(completed.to_int64())
  }
  if error.progress() != 0 {
    raise io_error(
      ContractViolation,
      error.operation(),
      progress=completed.to_int64(),
      message="interrupted operation reported committed bytes",
    )
  }
}

///|
/// Validate a byte count returned by a trait implementation.
fn validate_progress(
  operation : String,
  count : Int32,
  requested : Int32,
) -> Unit raise IoError {
  if count < 0 || count > requested {
    raise io_error(
      ContractViolation,
      operation,
      message="backend returned an invalid byte count",
    )
  }
}
