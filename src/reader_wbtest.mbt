///|
fn bytesof(xs : Array[Byte]) -> Bytes {
  Bytes::from_array(xs)
}

///|
fn reader_error(f : () -> Unit raise PsdError) -> String {
  try {
    f()
    "none"
  } catch {
    e => e.name()
  }
}

///|
fn reader_slice() -> Bytes {
  bytesof([
    b'\x7F', b'\x12', b'\x34', b'\xFF', b'\xFF', b'\x7F', b'\xFF', b'\xFF', b'\xFF',
    b'\x00', b'\x00', b'\x00', b'\x01', b'\x00', b'\x00', b'\x00', b'\x02', b'\x01',
    b'\x80', b'\x00', b'\x38', b'\x42', b'\x50', b'\x53', b'\x02', b'\x61', b'\x62',
    b'\x00',
  ])
}

///|
test "read_u8" {
  let r = ByteReader::new(reader_slice())
  assert_eq(r.read_u8().reinterpret_as_int(), 127)
  assert_eq(r.pos, 1)
}

///|
test "read_u16" {
  let r = ByteReader::new(reader_slice())
  assert_eq(r.read_u16(), 0x7F12)
}

///|
test "read_i16 negative" {
  let r = ByteReader::new(bytesof([b'\xFF', b'\xFF']))
  assert_eq(r.read_i16(), -1)
}

///|
test "read_u32 max" {
  let r = ByteReader::new(bytesof([b'\x7F', b'\xFF', b'\xFF', b'\xFF']))
  assert_eq(r.read_u32(), 2147483647)
}

///|
test "read_i32 negative" {
  let r = ByteReader::new(bytesof([b'\xFF', b'\xFF', b'\xFF', b'\xFF']))
  assert_eq(r.read_i32(), -1)
}

///|
test "read_u64" {
  let r = ByteReader::new(
    bytesof([
      b'\x00', b'\x00', b'\x00', b'\x01', b'\x00', b'\x00', b'\x00', b'\x02',
    ]),
  )
  assert_eq(r.read_u64(), 4294967298L)
}

///|
test "read_fixed_16_16" {
  let r = ByteReader::new(bytesof([b'\x00', b'\x01', b'\x80', b'\x00']))
  assert_eq(r.read_fixed_16_16(), 1.5)
}

///|
test "read_i64_to_i32 narrows and detects truncation" {
  let positive = ByteReader::new(
    bytesof([
      b'\x00', b'\x00', b'\x00', b'\x00', b'\x00', b'\x00', b'\x00', b'\x2A',
    ]),
  )
  assert_eq(positive.read_i64_to_i32(), 42)
  let negative = ByteReader::new(
    bytesof([
      b'\xFF', b'\xFF', b'\xFF', b'\xFF', b'\xFF', b'\xFF', b'\xFF', b'\xFE',
    ]),
  )
  assert_eq(negative.read_i64_to_i32(), -2)
  let short = ByteReader::new(bytesof([b'\x00', b'\x00', b'\x00', b'\x00']))
  assert_eq(reader_error(() => ignore(short.read_i64_to_i32())), "Truncated")
}

///|
test "read_string4 keeps spaces" {
  let r = ByteReader::new(bytesof([b'm', b'u', b'l', b' ']))
  assert_eq(r.read_string4(), "mul ")
}

///|
test "read_pascal_string_padded" {
  let r = ByteReader::new(bytesof([b'\x02', b'a', b'b', b'\x00']))
  assert_eq(r.read_pascal_string_padded(4), "ab")
  assert_eq(r.pos, 4)
}

///|
test "read_bytes and remaining" {
  let r = ByteReader::new(reader_slice())
  assert_eq(r.read_bytes(3).length(), 3)
  assert_eq(r.remaining(), 25)
}

///|
test "skip advances position" {
  let r = ByteReader::new(reader_slice())
  r.skip(4)
  assert_eq(r.pos, 4)
}

///|
test "nested set_limit and restore_limit" {
  let r = ByteReader::new(reader_slice())
  r.set_limit(4)
  assert_eq(r.remaining(), 4)
  ignore(r.read_u16())
  r.restore_limit()
  assert_eq(r.remaining(), 26)
}

///|
test "peek does not move" {
  let r = ByteReader::new(reader_slice())
  assert_eq(r.peek(0, 4), bytesof([b'\x7F', b'\x12', b'\x34', b'\xFF']))
  assert_eq(r.pos, 0)
}

///|
test "truncated u8" {
  let r = ByteReader::new(Bytes::make(0, b'\x00'))
  assert_eq(reader_error(() => ignore(r.read_u8())), "Truncated")
}

///|
test "truncated u16" {
  let r = ByteReader::new(bytesof([b'\x01']))
  assert_eq(reader_error(() => ignore(r.read_u16())), "Truncated")
}

///|
test "truncated u32" {
  let r = ByteReader::new(bytesof([b'\x01', b'\x02']))
  assert_eq(reader_error(() => ignore(r.read_u32())), "Truncated")
}

///|
test "truncated read_bytes" {
  let r = ByteReader::new(bytesof([b'\x01', b'\x02', b'\x03']))
  assert_eq(reader_error(() => ignore(r.read_bytes(5))), "Truncated")
}

///|
test "truncated skip" {
  let r = ByteReader::new(bytesof([b'\x01', b'\x02']))
  assert_eq(reader_error(() => r.skip(4)), "Truncated")
}

///|
test "u32 over Int range" {
  let r = ByteReader::new(bytesof([b'\x80', b'\x00', b'\x00', b'\x00']))
  assert_eq(reader_error(() => ignore(r.read_u32())), "InvalidValue")
}

///|
test "seek_to backwards rejected" {
  let r = ByteReader::new(reader_slice())
  ignore(r.read_u16())
  assert_eq(reader_error(() => r.seek_to(0)), "InvalidValue")
}

///|
test "restore_limit without push rejected" {
  let r = ByteReader::new(reader_slice())
  assert_eq(reader_error(() => r.restore_limit()), "InvalidValue")
}
