# BufferUtils

[English](https://github.com/moonbit-community/BufferUtils/blob/main/README.md) · [API 文档](https://mooncakes.io/docs/ZSeanYves/bufferutils) · [跨平台 CI](https://github.com/moonbit-community/BufferUtils/actions/workflows/ci.yml)

用 MoonBit 编解码二进制数据，解析分段到达的消息，在内存、文件和套接字之间传送字节。库只依赖 MoonBit Core，原生 I/O 直接调用操作系统。

源码已移交至 [moonbit-community/BufferUtils](https://github.com/moonbit-community/BufferUtils)，请在[社区仓库反馈问题](https://github.com/moonbit-community/BufferUtils/issues)。Mooncakes 模块名和导入路径前缀仍为 `ZSeanYves/bufferutils`。

| 包路径前缀为 `ZSeanYves/bufferutils/` | 适合场景 | 后端 |
| --- | --- | --- |
| `buffer` | 共享字节、可写缓冲区、读游标、大小端编解码、分段输入 | Native、JS、Wasm、Wasm GC |
| `io` | 同步读写、定位、缓冲、按行或分隔符读取、流适配 | Native、JS、Wasm、Wasm GC |
| `async_io` | Core 异步文件和 TCP、按字节限流的双工流、双向转发 | Native |
| `native` | 阻塞文件和 TCP、向量读写、只读文件映射 | Native |

## 解析分段到达的消息

在模块目录执行 `moon add ZSeanYves/bufferutils@0.40.1`。把示例保存为 `frame_test.mbt`，在 `moon.pkg` 里添加以下导入。在应用源码中使用时去掉 `for "test"`。

```moonbit
import {
  "ZSeanYves/bufferutils/buffer",
  "ZSeanYves/bufferutils/io",
} for "test"
```

下面的消息由两字节大端长度和 UTF-8 正文组成。长度字段被拆到两个独立的数据包里，解码器可以跨包读取这个字段，无需先合并整条消息。

```mbt
test "解析分段到达的消息" {
  let out = @buffer.BytesMut::new(max_capacity=1024)
  out.put_u16_be(6U.to_uint16())
  out.put_utf8("月亮")
  let frame = out.freeze()
  out.clear()
  out.put_utf8("next")

  let packets = @buffer.SegmentedBuf::new()
  let bytes = frame.as_bytes_view()
  packets.push(@buffer.SharedBytes::copy_from_bytes(bytes[:1]))
  packets.push(@buffer.SharedBytes::copy_from_bytes(bytes[1:]))
  let n = @buffer.Buf::get_u16_be(packets).to_int()
  let input = @io.BufReaderAdapter::new(packets)
  let payload = @io.Take::new(input, n.to_int64())
  assert_eq(@io.read_to_string(payload), "月亮")
  assert_eq(out.freeze().to_bytes(), b"next")
}
```

`Take` 只限制最多能读多少字节。如果协议要求长度必须满足，使用 `read_exact_fixed` 捕获提前结束的输入。解析外部数据时，先按协议限制长度，再分配内存。一直读到 EOF 或分隔符的操作会持续累积数据。

## 数据归属与开销

缓冲区接口参考了 [Rust bytes](https://docs.rs/bytes/latest/bytes/)。MoonBit 允许多个变量指向同一个可变对象。需要独立快照时调用 `freeze()`，需要分别修改两段数据时调用 `split_to` 或 `split_off`。这些操作共享原分配，后续写入时才分离需要保留的数据。

- `SharedBytes::from_bytes`、`slice(start, end)` 和 `split_at` 共享底层存储。索引相对当前片段，区间左闭右开。小片段也会保留整个原分配，且 `BytesView::data()` 可以访问父数组。用 `to_bytes()` 取得紧凑的值，或用 `copy_from_bytes` 明确要求独立副本。
- `BytesMut::view()` 借用到下次修改，`fill_buf()` 借用到下次操作同一读取器。可写回调使用临时存储，保留下来的可变视图不会改写后续快照。
- `capacity()` 包含已预留的空间。只有追加时可以免分配，`try_reclaim(n)` 才返回真。`max_capacity` 限制逻辑长度。使用 `unsafe_adopt_fixed_array` 时，调用方必须放弃对整个数组的**所有可写引用**。
- 标量读取失败或 `get_utf8` 遇到非法编码时，游标保持原位。流式 `lines()` 已经消耗出错的那一行，可以接着处理下一行。

## 短读写和出错恢复

与 [std::io::Read](https://doc.rust-lang.org/std/io/trait.Read.html) 类似，单次读写可以只完成一部分。非空读取返回零通常表示 EOF。同步 `MemoryPipe` 暂时无数据时也返回零，写入后可以再读。需要等待和背压时使用 `duplex`。

- `@io.copy` 由调用方决定何时刷新，`@async_io.copy` 在成功返回前刷新。默认块大小为 8192 字节，两者都用 `Int64` 统计已复制字节。
- `IoError::details()` 提供错误类别、操作、路径、系统错误码和进度。复制出错时，进度按目的端已接收的字节计算。源端可能已经多读，直接从头重试可能重复写入。
- `BufWriter` 排空失败后只保留未写出的后缀。可以用 `flush` 重试，或用 `into_parts` 取回后缀。结束写入时显式调用 `finish`。读取器的 `into_shared_parts` 可同时交还底层来源和预读数据。同一缓冲方向应由一个调用方驱动。
- 自定义读写方法应返回范围内的计数，发生错误时应未传输任何字节。借用的缓冲区不能留到调用结束后，只有共享写入允许保留输入。轮询返回 `None` 时不得传输数据。完整读写会重试零进度的 `Interrupted`，非空写入停滞则报 `WriteZero`。

## 原生异步 I/O

在测试导入列表中同时加入 `"ZSeanYves/bufferutils/async_io"` 和 `"moonbitlang/core/async"`。在 `moon.pkg` 中设置 `supported_targets = "native"`，用 `moon test --target native` 运行示例。

```mbt
async test "读到 EOF 后仍可回复" {
  let (client, server) = @async_io.duplex(capacity=4)
  @async_io.write_all(client, b"ping")
  @async_io.AsyncWrite::shutdown(client)
  assert_eq(@async_io.read_to_end(server), b"ping")
  @async_io.write_all(server, b"pong")
  @async_io.AsyncWrite::shutdown(server)
  assert_eq(@async_io.read_to_end(client), b"pong")
}
```

与 [Tokio duplex](https://docs.rs/tokio/latest/tokio/io/fn.duplex.html) 一样，容量按**每个方向未读的字节数**计算。读走多少，写入端就重新获得多少空间。一次要写的数据超过剩余容量时，需要对端并发读取。`copy_bidirectional` 在一侧读到 EOF 后只关闭对端的写方向，反向仍可继续传输。

取消 `AsyncLines` 或 `AsyncSplit` 的 `next` 后，继续使用同一个迭代器即可保留未完成的记录。`AsyncBufWriter` 会在下一次等待前扣除已写出的前缀。允许安全取消的写入在背压下可以中断，此时 `copy` 可能已从来源取走尚未写出的输入。其他写入器会先完成当前块，再响应取消，因此取消可能延迟。只有取消等待中的写入能保证零字节提交时，才应让 `is_write_cancel_safe` 返回真。

## 文件与映射

`@async_io.AsyncFile` 串行更新文件偏移，刷新时会同步到存储设备。`copy_file` 在截断目标前比较两个已打开文件的身份，可以识别指向同一文件的链接。它直接覆盖目标，失败或取消时可能只写入一部分。

`@native.NativeFile` 提供阻塞操作。需要持久化时调用 `sync_data` 或 `sync_all`，并用 `@io.Close::close` 检查关闭错误。向量读取请提供互不重叠的目标区间。Windows 文件每次处理一个非空片段，三套系统的 TCP 都支持向量读写。

`@native.MappedBytes` 支持最大 2,147,483,647 字节的普通文件。`slice(start, length)` 的第二个参数为长度，每个视图有独立游标，关闭父视图后子视图仍然有效。`write_mapped` 可能短写，不会推进映射游标。**所有视图关闭前，务必保持映射文件不变。** 外部截断可能导致进程崩溃。无法保证文件稳定时请先复制数据。

## 开发与验证

[Rust 对照、基准、覆盖率与原生并发测试](https://github.com/moonbit-community/BufferUtils/blob/main/tests/README.md) · [Apache 2.0 许可证](https://github.com/moonbit-community/BufferUtils/blob/main/LICENSE)
