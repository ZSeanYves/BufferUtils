///|
let async_test_dir = ".tmp/bufferutils-async-tests"

///|
async fn ensure_async_test_dir() -> Unit {
  if !@fs.exists(".tmp") {
    @fs.mkdir(".tmp")
  }
  if !@fs.exists(async_test_dir) {
    @fs.mkdir(async_test_dir)
  }
}

///|
async test "async copy reuses bounded chunks and reports committed progress" {
  ensure_async_test_dir()
  let source = async_test_dir + "/copy-source.bin"
  let destination = async_test_dir + "/copy-destination.bin"
  let data = b"0123456789abcdef"
  @async_io.write_file(source, data[:])
  @async_io.write_file(destination, b"old contents longer than the new payload")
  let observations : Array[Int64] = []
  let progress = @async_io.copy_file(source, destination, buffer_size=3, on_progress=fn(
    current,
  ) {
    observations.push(current.bytes_copied)
  })
  assert_eq(progress.bytes_copied, data.length().to_int64())
  assert_eq(observations, [3, 6, 9, 12, 15, 16])
  assert_eq(@async_io.read_file(destination), data)
}

///|
async test "async copy rejects a non-positive buffer size before opening files" {
  let failed = try {
    ignore(
      @async_io.copy_file("unused-source", "unused-destination", buffer_size=0),
    )
    false
  } catch {
    _ => true
  }
  assert_eq(failed, true)
}

///|
async test "async copy cancellation leaves only committed progress observable" {
  ensure_async_test_dir()
  let source = async_test_dir + "/cancel-source.bin"
  let destination = async_test_dir + "/cancel-destination.bin"
  let data = Bytes::makei(1024 * 1024, i => (i % 251).to_byte())
  @async_io.write_file(source, data[:])
  @async_io.write_file(destination, b"")
  let mut committed = 0L
  let mut cancelled = false
  @async.with_task_group(root => {
    let task = root.spawn(() => {
      @async_io.copy_file(source, destination, buffer_size=1, on_progress=fn(
        current,
      ) {
        committed = current.bytes_copied
      })
    })
    @async.pause()
    task.cancel()
    try task.wait() catch {
      @async.WaitedTaskAlreadyCancelled => cancelled = true
      error => raise error
    } noraise {
      _ => ()
    }
  })
  assert_eq(cancelled, true)
  assert_eq(committed < data.length().to_int64(), true)
  if @fs.exists(destination) {
    assert_eq(@async_io.read_file(destination).length().to_int64(), committed)
  }
}

///|
async test "copy_file refuses a second path to the source before truncation" {
  ensure_async_test_dir()
  let path = async_test_dir + "/self.bin"
  @async_io.write_file(path, b"original")
  let refused = try {
    ignore(@async_io.copy_file(path, async_test_dir + "/./self.bin"))
    false
  } catch {
    err => async_error_has_kind(err, @syncio.InvalidInput)
  }
  assert_eq(@async_io.read_file(path), b"original")
  assert_true(refused)
}

///|
async test "missing copy source reports NotFound without modifying the destination" {
  ensure_async_test_dir()
  let path = async_test_dir + "/keep.bin"
  @async_io.write_file(path, b"keep")
  let missing = try {
    ignore(@async_io.copy_file(async_test_dir + "/missing-source.bin", path))
    false
  } catch {
    err => async_error_has_kind(err, @syncio.NotFound)
  }
  assert_eq(@async_io.read_file(path), b"keep")
  assert_true(missing)
}

///|
async test "copy_file refuses non-regular input and output before truncation" {
  if @async.platform is Windows {
    return
  }
  ensure_async_test_dir()
  let path = async_test_dir + "/regular.bin"
  @async_io.write_file(path, b"unchanged")
  for (source, target) in [("/dev/null", path), (path, "/dev/null")] {
    let rejected = try {
      ignore(@async_io.copy_file(source, target))
      false
    } catch {
      err => async_error_has_kind(err, @syncio.InvalidInput)
    }
    assert_true(rejected)
    assert_eq(@async_io.read_file(path), b"unchanged")
  }
}
