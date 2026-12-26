mod bench;

use bytes::{Buf, BufMut, Bytes, BytesMut};
use std::fmt::Write as _;
use std::io::{self, BufRead, BufReader, Cursor, Read, Seek, SeekFrom, Write};

fn hex(data: &[u8]) -> String {
    let mut s = String::with_capacity(data.len() * 2);
    for byte in data {
        write!(&mut s, "{byte:02x}").unwrap();
    }
    s
}

fn edits() {
    let mut buf = BytesMut::with_capacity(32);
    let mut snapshot = Bytes::new();
    let mut seed = 7u32;
    for i in 0..8192 {
        seed = seed.wrapping_mul(1664525).wrapping_add(1013904223);
        let n = (seed >> 8) as usize % (buf.len() + 1);
        if buf.len() > 128 {
            buf.truncate(64);
        } else {
            match seed >> 28 {
                0 => buf.advance(n),
                1 => buf.truncate(n),
                2 => buf.resize((seed >> 16) as usize % 128, seed as u8),
                3 => snapshot = buf.split_to(n).freeze(),
                4 => {
                    let mut tail = buf.split_off(n);
                    tail.put_u8(seed as u8);
                    buf.unsplit(tail);
                }
                5 => buf.extend_from_within(n..),
                6 => snapshot = buf.clone().freeze(),
                7 => buf.extend_from_slice(&snapshot),
                8 => buf.put_u16(seed as u16),
                9 => buf.put_u16_le(seed as u16),
                10 => buf.put_u32(seed),
                11 => buf.put_i32_le(seed as i32),
                12 => buf.put_u64((seed as u64) << 25),
                13 => buf.put_i64_le(seed as i32 as i64),
                14 => buf.reserve(n),
                _ => buf.put_u8(seed as u8),
            }
        }
        println!("edit {i} {} {}", hex(&buf), hex(&snapshot));
    }
}

fn decode() {
    let data: Vec<u8> = (0..73).map(|i| (i * 57 + 19) as u8).collect();
    for split in 0..=data.len() {
        let mut parts = Buf::chain(&data[..split], &data[split..]);
        parts.get_u8();
        while parts.has_remaining() {
            let a = parts.get_i16();
            let b = parts.get_u16_le();
            let c = parts.get_i32_le();
            let d = parts.get_u64();
            let e = parts.get_i64_le();
            println!("field {split} {a} {b} {c} {d} {e} {}", parts.remaining());
        }
    }
}

fn streams() -> io::Result<()> {
    let input: Vec<u8> = (0..129).map(|i| (i * 9 % 17) as u8).collect();
    for size in 1..=16 {
        let mut cursor = Cursor::new(input.clone());
        let mut r = BufReader::with_capacity(size, &mut cursor);
        for _ in 0..5 {
            let mut part = Vec::new();
            r.read_until(4, &mut part)?;
            println!("record {size} {} {}", r.stream_position()?, hex(&part));
            r.seek_relative(1)?;
        }
        let mut writer = Vec::new();
        let mut source = r.take(12).chain(&b"end"[..]);
        let total = io::copy(&mut source, &mut writer)?;
        println!("copy {size} {total} {}", hex(&writer));
        let pos = cursor.seek(SeekFrom::End(3))?;
        cursor.write_all(b"x")?;
        println!("gap {pos} {}", hex(cursor.get_ref()));
    }
    Ok(())
}

async fn duplex() -> io::Result<()> {
    use tokio::io::{AsyncReadExt, AsyncWriteExt};
    for size in 1..=16 {
        let (mut a, mut b) = tokio::io::duplex(size);
        let data: Vec<u8> = (0..33).map(|i| (i + size) as u8).collect();
        let written = a.write(&data).await?;
        let first = b.read_u8().await?;
        let extra = a.write(&data[written..]).await?;
        a.shutdown().await?;
        let mut rest = Vec::new();
        b.read_to_end(&mut rest).await?;
        b.write_all(b"!").await?;
        b.shutdown().await?;
        let mut reply = Vec::new();
        a.read_to_end(&mut reply).await?;
        println!(
            "flow {size} {written} {first} {extra} {} {}",
            hex(&rest),
            hex(&reply)
        );
    }
    Ok(())
}

fn main() -> io::Result<()> {
    let rt = tokio::runtime::Builder::new_current_thread().build()?;
    if std::env::args().nth(1).as_deref() == Some("bench") {
        return bench::run(&rt);
    }
    edits();
    decode();
    streams()?;
    rt.block_on(duplex())?;
    println!("file {}", hex(&b"..file.."[2..6]));
    Ok(())
}
