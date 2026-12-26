///|
pub type AsyncSeekFrom = @io.SeekFrom

///|
pub(open) trait AsyncSeek {
  async fn seek(Self, AsyncSeekFrom) -> Int64
  async fn stream_position(Self) -> Int64 = _
  async fn rewind(Self) -> Unit = _
}

///|
impl AsyncSeek with fn stream_position(self) {
  self.seek(Current(0))
}

///|
impl AsyncSeek with fn rewind(self) {
  ignore(self.seek(Start(0)))
}

///|
pub(open) trait AsyncClose {
  async fn close(Self) -> Unit
  fn is_closed(Self) -> Bool
}
