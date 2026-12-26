///|
/// Completed bytes for one asynchronous streaming copy.
#derive(Eq, @debug.Debug)
pub(all) struct CopyProgress {
  bytes_copied : Int64
}

///|
/// Copy a file through a reusable fixed-size buffer.
///
/// This adapter is intentionally separate from the synchronous core and uses
/// `moonbitlang/core/async`'s binary I/O, cancellation, and file
/// implementations. The progress callback runs only after a chunk has been
/// fully accepted by the destination, so its value remains valid if the task
/// is cancelled later.
pub async fn copy_file(
  source_path : StringView,
  destination_path : StringView,
  buffer_size~ : Int32 = 8192,
  on_progress? : (CopyProgress) -> Unit,
) -> CopyProgress {
  if buffer_size <= 0 {
    raise @syncio.io_error(
      @syncio.InvalidInput,
      "copy_file",
      message="buffer_size must be positive",
    )
  }
  let source = open_file(source_path, mode=@fs.ReadOnly)
  defer source.close()
  if source.kind() != @fs.Regular {
    raise @syncio.io_error(
      @syncio.InvalidInput,
      "copy_file",
      message="expected a regular source file",
    )
  }
  let destination = open_file(
    destination_path,
    mode=@fs.WriteOnly,
    create_mode=@fs.OpenOrCreate,
  )
  defer destination.close()
  if destination.kind() != @fs.Regular {
    raise @syncio.io_error(
      @syncio.InvalidInput,
      "copy_file",
      message="expected a regular destination file",
    )
  }
  match prepare_copy_ffi(source.fd(), destination.fd()) {
    0 => ()
    -1 =>
      raise @syncio.io_error(
        @syncio.InvalidInput,
        "copy_file",
        message="source and destination are the same file",
      )
    code =>
      raise map_async_error(
        "copy_file",
        @os_error.OsError::from_errno(code, context="prepare destination"),
      )
  }
  { bytes_copied: copy_chunks(source, destination, buffer_size, on_progress?), }
}

///|
/// Read a complete file using the async runtime's buffered reader.
pub async fn read_file(path : StringView) -> Bytes {
  let source = open_file(path, mode=@fs.ReadOnly)
  defer source.close()
  source.read_all() catch {
    err => raise map_async_error("read_file", err)
  }
}

///|
/// Write a complete immutable byte view through the async runtime.
pub async fn write_file(path : StringView, data : BytesView) -> Unit {
  let destination = open_file(
    path,
    mode=@fs.WriteOnly,
    create_mode=@fs.CreateOrTruncate,
  )
  defer destination.close()
  destination.write(data) catch {
    err => raise map_async_error("write_file", err)
  }
}
