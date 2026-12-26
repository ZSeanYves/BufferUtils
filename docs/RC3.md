# BufferUtils 0.40.0-rc.3 采用评估

2026-12-26，基于 `b3fb0b4` 的本地候选源码。本文接续 [rc.2 审计](AUDIT_2026-12-26.md)。

**推荐用于共享字节、协议解析和同步流。** macOS 与 Linux ARM64 上的异步和原生路径可以进入项目试用。对频繁小块异步复制、要求内核零拷贝或需要 Windows 运行保证的项目，仍建议先验证目标负载。当前证据不足以支持全面替代 Rust 的结论。

## 哪些路径可以免去载荷复制

这里的零拷贝指操作期间复用原始载荷存储。引用计数、范围描述符、异步任务和内核内部工作仍有成本。参照 [Rust Bytes](https://docs.rs/bytes/latest/bytes/struct.Bytes.html) 和 [BytesMut](https://docs.rs/bytes/latest/bytes/struct.BytesMut.html) 的共享范围与冻结语义，重点验证存储身份、切片偏移以及别名写入后的隔离。

| 路径 | 实际行为 | 限制 |
| --- | --- | --- |
| `SharedBytes::from_bytes` | native 直接保留 Core 不可变字节及范围 | JS、Wasm、Wasm GC 对输入复制一次。小切片会保留整个底层分配 |
| `clone`、`slice`、`split_at`、`freeze` | 共享底层分配 | 可写回调仍需暂存，以防逃逸的可变视图修改快照 |
| 同步或异步内存流 | 未预分配的写入器可接收首段并合并同一底层分配的相邻范围 | 非连续数据、扩容、后续独立写入可能复制。普通借用写入必须在返回前释放借用 |
| 共享双工队列 | 可在短写和背压期间保留不可变范围 | 普通 `write` 仍需复制，生产者可能立即复用输入 |
| 映射文件到阻塞文件或 TCP | `write_mapped` 在映射锁内直接调用系统写入，不创建中间 MoonBit 字节数组 | 单次写入可能短写，需按已写长度重试。映射期间禁止外部截断源文件 |
| 普通异步流、文件和 TCP | `copy`、`copy_file` 复用有界缓冲区。普通 `read_to_shared_bytes` 直接填充最终分配 | 扩容会移动已有数据。整块内存仍受 `Int32` 限制 |

[共享流测试](../src/async_io/shared_stream_test.mbt)把带偏移的 10,000 字节范围按 1,024 字节读取，通过容量 257 的双工队列，再按 103 字节写入内存。测试同时检查底层对象相同、偏移仍为 7、内容一致以及追加后快照不变。[原生测试](../src/native/native_test.mbt)验证映射子视图、短写循环、关闭和越界。

[MoonBit FFI](https://docs.moonbitlang.com/en/latest/language/ffi.html) 的所有权约定用于传递已有引用。[原生桥接](../src/buffer/bytes.c)依赖当前 native 后端的字节数组表示，版本升级后应复跑存储身份测试和消毒器。映射地址只在同步调用期间有效，未伪造成由运行时管理的字节对象。

[Tokio copy](https://docs.rs/tokio/latest/tokio/io/fn.copy.html) 也使用缓冲区并在 EOF 刷写。[Rust 标准库 copy](https://doc.rust-lang.org/stable/std/io/fn.copy.html) 在合适的 Linux 句柄上可使用内核路径。当前未接入 [copy_file_range](https://man7.org/linux/man-pages/man2/copy_file_range.2.html) 或 sendfile。将阻塞系统调用直接放进异步循环会拖住其他任务，后续实现需要同时处理调度、短写、取消与回退。

## API 和可靠性

- 已移除独立 async 模块，唯一外部 Mooncakes 依赖为 `moonbitlang/x@0.5.10`。文件和 TCP 适配器使用 `moonbitlang/core/async` 的类型。详见[迁移指南](MIGRATION.md)及[接口清单](API_ALLOWLIST.txt)。
- 异步复制、双向复制和错误进度改为 `Int64`。单次读写、范围和数组长度仍为 `Int32`。验证了 4 GiB 加 7 字节的逻辑流，以及本地独立消费项目中的 2 GiB 加 7 字节真实文件。后者使用稀疏源文件，跨界处写有标记，进度、长度及 `cmp` 均一致。
- `copy_file` 在截断前检查打开的文件身份和类型，按完成的块报告进度。macOS 上使用真实硬链接和符号链接复测，两个别名均被拒绝且原内容保留。覆盖写入不保证原子替换或落盘。取消或失败可能留下部分文件。对有缓冲的目标，错误进度表示已接收的字节，未刷出的尾部需从写入器恢复。
- 首次将 `buffer` 加入 UBSan 后，偏移 4 读取 64 位整数触发未对齐加载。游标现复用 `Buf` 逐字节解码，异步整数读取也移除了宽指针加载。[回归测试](../src/buffer/buffer_test.mbt)覆盖偏移 0 至 7、两种字节序和 16、32、64 位整数。复测保留了对齐检查。

## 本地验证

| 环境 | 结果 |
| --- | --- |
| macOS ARM64，MoonBit 1.0.0-rc3 正式通道和 12 月 25 日 nightly | 两套工具链各通过 native 159 项，JS、Wasm、Wasm GC 各 76 项。严格检查无告警 |
| Ubuntu 24.04.4 ARM64 虚拟机，nightly，Zig 0.15.2 提供的 Clang 20 及 musl | release 原生 159 项通过。独立消费项目编译、测试和运行通过 |
| macOS 原生 release 消毒器 | `buffer`、`native`、`async_io` 的 ASan + UBSan 和 TSan 各通过 110 项 |
| macOS nightly 覆盖率 | 核心包 2,394 / 2,518，合计 95.08%。buffer 98.1%，io 96.6%，async_io 93.7%，native 90.7%。该数字不衡量 C 分支覆盖率 |
| Windows x86-64 | 三份 C 源码已交叉编译为目标文件。尚未在 Windows 上链接与运行 |

独立消费验证使用本地打包内容和临时工作区。未上传 Mooncakes，未验证注册表安装。发布前仍须按[发布流程](RELEASE.md)检查同一提交的多平台 CI、消毒器、性能及发布后消费结果。

## 与 Rust 的耗时对照

本机 Apple M4，MoonBit nightly release，对照 Rust 1.101.0、bytes 1.12.2、Tokio 1.55.0。三批共 21 个配对数据点，每个数据点每批预热 10 次、测量 30 次。表中为三批 MoonBit / Rust 单次耗时比的中位数，低于 1 表示 MoonBit 本次耗时更短。

| 工作负载 | 1 KiB | 1 MiB |
| --- | ---: | ---: |
| 共享克隆 | 0.35× | 0.34× |
| 共享切片 | 0.71× | 0.71× |
| 共享分割 | 0.94× | 0.94× |
| 同步缓冲小读 | 0.74× | 0.68× |
| 同步缓冲小写 | 1.83× | 1.84× |
| 每次最多写 16 字节 | 1.40× | 未测 |
| 普通异步复制 | 7.74× | 1.85× |

共享操作只测描述符，切片测的是完整范围。[MoonBit 夹具](../src/bench/main.mbt)在循环结束后观察结果，[Rust 夹具](../bench/rust-reference/src/main.rs)逐次调用 `black_box`。这会影响耗时比，不能据此推断实际项目中的克隆速度。1 KiB 指重复内存流的输入分块大小，不能解读为单次网络请求延迟。

普通异步复制的读写两端都执行复制，无法用这组耗时推算共享双工路径的速度。初版 rc.3 的 1 KiB 和 1 MiB 耗时比为 9.43×、2.08×。最终版本让普通读取和取消判断留在当前协程内，复用同步的读计数检查，仍保护整块写入。同步写入将重试循环中的闭包改为直接分派，避免每次短写都调用闭包。

rc.2 同机对应的耗时比为 8.09×、1.89×。两次测量分别校准迭代数，机器负载也有变化，小幅差异不宜解读为稳定提升。

三批样本的质量、结构计数、复制计数和异步控制项检查均通过。以同机 rc.2 为基准，21 个配对数据点均通过仓库的 15% 回退检查。直接套用仓库 Ubuntu x86-64 基准时，克隆、切片、分割各两个尺寸共六项未通过。跨架构结果不能确认 Linux 是否回退，也不满足发布性能门槛。保留原基准，待同平台 CI 验证。

下一轮优先分析每块异步调度、同步小块写入和批量向量写入的成本，见[测量方法](PERFORMANCE.md)。
