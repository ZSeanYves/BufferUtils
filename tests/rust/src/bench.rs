use bytes::{Buf, BufMut, Bytes, BytesMut};
use std::hint::black_box;
use std::io::{self, BufWriter, Cursor, Read, Seek, Write};
use std::time::Instant;
use tokio::runtime::Runtime;

fn measure(name: &str, batch: i32, mut work: impl FnMut() -> io::Result<i32>) -> io::Result<()> {
    let expected = work()?;
    let mut times = [0; 7];
    for time in &mut times {
        let start = Instant::now();
        let mut result = 0i32;
        for _ in 0..batch {
            result = result.wrapping_add(black_box(work()?));
        }
        *time = start.elapsed().as_nanos() / batch as u128;
        assert_eq!(result, expected.wrapping_mul(batch));
    }
    times.sort_unstable();
    println!("{name} {expected} {} ns", times[3]);
    Ok(())
}

pub fn run(rt: &Runtime) -> io::Result<()> {
    let data = Bytes::from(
        (0..4194304)
            .map(|i| (i * 17 + 13) as u8)
            .collect::<Vec<_>>(),
    );
    measure("slice", 4, || {
        let mut sum = 0;
        for i in 0..1000000 {
            let pos = (i * 37) & 65535;
            let part = data.slice(pos..pos + 64);
            sum += i32::from(part[63]);
        }
        Ok(sum)
    })?;
    measure("u32", 16, || {
        let mut buf = BytesMut::with_capacity(1048576);
        for i in 0..262144 {
            buf.put_u32_le(i * 37);
        }
        let mut input = black_box(buf.freeze());
        let mut sum = 0u32;
        while input.has_remaining() {
            sum = sum.wrapping_add(input.get_u32_le());
        }
        Ok(sum as i32)
    })?;
    let mut cursor = Cursor::new(data.to_vec());
    measure("read-to-end", 32, || {
        cursor.rewind()?;
        let mut result = Vec::new();
        cursor.read_to_end(&mut result)?;
        Ok(result.len() as i32 + i32::from(result[31]))
    })?;
    let packet = &data[..63];
    measure("buffered-write", 16, || {
        let mut writer = BufWriter::with_capacity(8192, Vec::new());
        for _ in 0..65536 {
            writer.write_all(packet)?;
        }
        writer.flush()?;
        let result = writer.get_ref();
        Ok(result.len() as i32 + i32::from(result[31]))
    })?;
    measure("async-copy", 128, || {
        rt.block_on(async {
            let mut out = Vec::new();
            let n = tokio::io::copy(&mut &data[..], &mut out).await?;
            Ok(n as i32 + i32::from(out[31]))
        })
    })?;
    measure("async-buffered-copy", 16, || {
        rt.block_on(async {
            let mut input = tokio::io::BufReader::with_capacity(8192, &data[..]);
            let mut out = Vec::new();
            let n = tokio::io::copy(&mut input, &mut out).await?;
            Ok(n as i32 + i32::from(out[31]))
        })
    })?;
    measure("duplex", 32, || {
        rt.block_on(async {
            use tokio::io::{AsyncReadExt, AsyncWriteExt};
            let (mut out, mut input) = tokio::io::duplex(4096);
            let mut dst = vec![0; 4096];
            let mut sum = 0;
            for (i, part) in data.as_chunks::<4096>().0.iter().enumerate() {
                out.write_all(part).await?;
                input.read_exact(&mut dst).await?;
                sum += i32::from(dst[i]);
            }
            Ok(sum)
        })
    })
}
