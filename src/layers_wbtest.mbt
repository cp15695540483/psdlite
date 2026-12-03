///|
fn push_u32(out : Array[Byte], v : Int32) -> Unit {
  out.push(((v >> 24) & 0xFF).to_byte())
  out.push(((v >> 16) & 0xFF).to_byte())
  out.push(((v >> 8) & 0xFF).to_byte())
  out.push((v & 0xFF).to_byte())
}

///|
fn push_u16(out : Array[Byte], v : Int32) -> Unit {
  out.push(((v >> 8) & 0xFF).to_byte())
  out.push((v & 0xFF).to_byte())
}

///|
fn header_bytes(
  version : Int32,
  channels : Int32,
  height : Int32,
  width : Int32,
  depth : Int32,
  mode : Int32,
) -> Bytes {
  let out : Array[Byte] = [b'8', b'B', b'P', b'S']
  push_u16(out, version)
  for _ in 0..<6 {
    out.push(b'\x00')
  }
  push_u16(out, channels)
  push_u32(out, height)
  push_u32(out, width)
  push_u16(out, depth)
  push_u16(out, mode)
  Bytes::from_array(out)
}

///|
test "8B64 with four byte length" {
  let r = ByteReader::new(
    Bytes::from_array([
      b'8', b'B', b'6', b'4', b'l', b'y', b'i', b'd', b'\x00', b'\x00', b'\x00',
      b'\x04', b'\x00', b'\x00', b'\x00', b'\x07',
    ]),
  )
  r.skip(8)
  assert_eq(read_block_length(r, "8B64", 2, 16, false), 4)
}

///|
test "8B64 with eight byte length" {
  let r = ByteReader::new(
    Bytes::from_array([
      b'8', b'B', b'6', b'4', b'l', b'y', b'i', b'd', b'\x00', b'\x00', b'\x00',
      b'\x00', b'\x00', b'\x00', b'\x00', b'\x04', b'\x00', b'\x00', b'\x00', b'\x07',
    ]),
  )
  r.skip(8)
  assert_eq(read_block_length(r, "8B64", 2, 20, false), 4)
}

///|
test "8BIM always four byte length" {
  let r = ByteReader::new(
    Bytes::from_array([
      b'8', b'B', b'I', b'M', b'l', b'y', b'i', b'd', b'\x00', b'\x00', b'\x00',
      b'\x04', b'\x00', b'\x00', b'\x00', b'\x07',
    ]),
  )
  r.skip(8)
  assert_eq(read_block_length(r, "8BIM", 2, 16, false), 4)
}

///|
test "invalid depth rejected" {
  let outcome = try {
    ignore(parse_header(ByteReader::new(header_bytes(1, 3, 10, 10, 9, 3))))
    "none"
  } catch {
    e => e.name()
  }
  assert_eq(outcome, "InvalidValue")
}

///|
test "too many channels rejected" {
  let outcome = try {
    ignore(parse_header(ByteReader::new(header_bytes(1, 57, 10, 10, 8, 3))))
    "none"
  } catch {
    e => e.name()
  }
  assert_eq(outcome, "InvalidValue")
}

///|
test "cmyk metadata parses but pixels are unsupported" {
  let header = parse_header(ByteReader::new(header_bytes(1, 4, 10, 10, 8, 4)))
  assert_eq(header.color_mode_name, "CMYK")
  let outcome = try {
    header.check_pixels()
    "none"
  } catch {
    e => e.name()
  }
  assert_eq(outcome, "UnsupportedFeature")
}
