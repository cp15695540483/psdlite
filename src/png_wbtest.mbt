///|
fn png_chunks(png : Bytes) -> Array[(String, Int32, Int32)] raise PsdError {
  let out : Array[(String, Int32, Int32)] = []
  let r = ByteReader::new(png)
  r.skip(8)
  while r.remaining() > 0 {
    let length = r.read_u32()
    let kind = r.read_string4()
    let start = r.pos
    r.skip(length + 4)
    out.push((kind, start, length))
  }
  out
}

///|
test "png signature and IHDR" {
  let png = encode_png(Rgba8Image::new(1, 1, 0xFF0000FF))
  assert_eq(png[0].to_int(), 0x89)
  assert_eq(png[1].to_int(), 0x50)
  assert_eq(png[2].to_int(), 0x4E)
  assert_eq(png[3].to_int(), 0x47)
  assert_eq(png[4].to_int(), 0x0D)
  assert_eq(png[5].to_int(), 0x0A)
  assert_eq(png[6].to_int(), 0x1A)
  assert_eq(png[7].to_int(), 0x0A)
  let r = ByteReader::new(png)
  r.skip(8)
  assert_eq(r.read_u32(), 13)
  assert_eq(r.read_string4(), "IHDR")
  assert_eq(r.read_u32(), 1)
  assert_eq(r.read_u32(), 1)
  assert_eq(r.read_u8().reinterpret_as_int(), 8)
  assert_eq(r.read_u8().reinterpret_as_int(), 6)
  assert_eq(r.read_u8().reinterpret_as_int(), 0)
  assert_eq(r.read_u8().reinterpret_as_int(), 0)
  assert_eq(r.read_u8().reinterpret_as_int(), 0)
}

///|
test "png chunk order and CRC" {
  let png = encode_png(Rgba8Image::new(2, 1, 0x11223344))
  let chunks = png_chunks(png)
  assert_eq(chunks.length(), 3)
  assert_eq(chunks[0].0, "IHDR")
  assert_eq(chunks[1].0, "IDAT")
  assert_eq(chunks[2].0, "IEND")
  let start = chunks[0].1
  let len = chunks[0].2
  let table = crc_table()
  let payload : Array[Byte] = []
  for i in 0..<(4 + len) {
    payload.push(png[start - 4 + i])
  }
  let expected = crc32(table, payload)
  let r = ByteReader::new(png)
  r.seek_to(start + len)
  assert_eq(r.read_u32_bits(), expected.to_int64())
}

///|
test "png zero width rejected" {
  let outcome = try {
    ignore(encode_png(Rgba8Image::new(0, 3, 0)))
    "none"
  } catch {
    e => e.name()
  }
  assert_eq(outcome, "InvalidValue")
}

///|
test "png 200x200 uses three stored blocks" {
  let png = encode_png(Rgba8Image::new(200, 200, 0x80A0C0FF))
  let length = (png[33].to_int() << 24) |
    (png[34].to_int() << 16) |
    (png[35].to_int() << 8) |
    png[36].to_int()
  assert_true(length > 65535)
  let mut blocks = 0
  let mut offset = 43
  let mut remaining = length - 6
  while remaining > 0 {
    let block = (png[offset + 1].to_int() << 8) | png[offset + 2].to_int()
    offset = offset + 5 + block
    remaining = remaining - 5 - block
    blocks = blocks + 1
  }
  assert_eq(blocks, 3)
}

///|
test "png pixel layout" {
  let img = Rgba8Image::new(2, 1, 0)
  img.set(0, 0, 0x0A0B0C0D)
  img.set(1, 0, 0x01020304)
  let png = encode_png(img)
  let start = 48
  assert_eq(png[start].to_int(), 0)
  assert_eq(png[start + 1].to_int(), 0x0A)
  assert_eq(png[start + 2].to_int(), 0x0B)
  assert_eq(png[start + 3].to_int(), 0x0C)
  assert_eq(png[start + 4].to_int(), 0x0D)
  assert_eq(png[start + 5].to_int(), 1)
  assert_eq(png[start + 6].to_int(), 0x02)
}
