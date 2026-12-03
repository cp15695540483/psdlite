///|
/// Minimal zero-dependency PNG encoder (8-bit RGBA, no interlace, stored
/// deflate blocks only).
fn crc_table() -> Array[UInt32] {
  let table : Array[UInt32] = []
  for n in 0..<256 {
    let mut c : UInt32 = n.reinterpret_as_uint()
    for _ in 0..<8 {
      if (c & 1) != 0 {
        c = (c >> 1) ^ 0xEDB88320
      } else {
        c = c >> 1
      }
    }
    table.push(c)
  }
  table
}

///|
fn crc32(table : Array[UInt32], bytes : Array[Byte]) -> UInt32 {
  let mut crc : UInt32 = 0xFFFFFFFF
  for b in bytes {
    let idx = ((crc ^ b.to_uint()) & 0xFF).reinterpret_as_int()
    crc = (crc >> 8) ^ table[idx]
  }
  crc ^ 0xFFFFFFFF
}

///|
fn adler32(bytes : Array[Byte]) -> UInt32 {
  let mut a = 1
  let mut b = 0
  for byte in bytes {
    a = (a + byte.to_int()) % 65521
    b = (b + a) % 65521
  }
  (b.reinterpret_as_uint() << 16) | a.reinterpret_as_uint()
}

///|
fn push_u32_be(buf : Array[Byte], v : UInt32) -> Unit {
  buf.push(((v >> 24) & 0xFF).reinterpret_as_int().to_byte())
  buf.push(((v >> 16) & 0xFF).reinterpret_as_int().to_byte())
  buf.push(((v >> 8) & 0xFF).reinterpret_as_int().to_byte())
  buf.push((v & 0xFF).reinterpret_as_int().to_byte())
}

///|
fn push_u16_le(buf : Array[Byte], v : Int32) -> Unit {
  buf.push((v & 0xFF).to_byte())
  buf.push(((v >> 8) & 0xFF).to_byte())
}

///|
fn push_chunk(
  out : Array[Byte],
  table : Array[UInt32],
  kind : String,
  data : Array[Byte],
) -> Unit {
  push_u32_be(out, data.length().reinterpret_as_uint())
  let kind_bytes : Array[Byte] = []
  for c in kind {
    kind_bytes.push(c.to_int().to_byte())
  }
  for b in kind_bytes {
    out.push(b)
  }
  for b in data {
    out.push(b)
  }
  let payload : Array[Byte] = []
  for b in kind_bytes {
    payload.push(b)
  }
  for b in data {
    payload.push(b)
  }
  push_u32_be(out, crc32(table, payload))
}

///|
fn zlib_stored(raw : Array[Byte]) -> Array[Byte] {
  let out : Array[Byte] = [b'\x78', b'\x01']
  let n = raw.length()
  let mut pos = 0
  if n == 0 {
    out.push(b'\x01')
    push_u16_le(out, 0)
    push_u16_le(out, 0xFFFF)
  }
  while pos < n {
    let len = if n - pos > 65535 { 65535 } else { n - pos }
    let is_final = pos + len == n
    out.push(if is_final { b'\x01' } else { b'\x00' })
    push_u16_le(out, len)
    push_u16_le(out, 65535 - len)
    for i in 0..<len {
      out.push(raw[pos + i])
    }
    pos = pos + len
  }
  push_u32_be(out, adler32(raw))
  out
}

///|
pub fn encode_png(img : Rgba8Image) -> Bytes raise PsdError {
  if img.width <= 0 || img.height <= 0 {
    raise InvalidValue("png size", 0)
  }
  let raw : Array[Byte] = []
  for y in 0..<img.height {
    raw.push(b'\x00')
    for x in 0..<img.width {
      let p = img.get(x, y)
      raw.push(((p >> 24) & 0xFF).reinterpret_as_int().to_byte())
      raw.push(((p >> 16) & 0xFF).reinterpret_as_int().to_byte())
      raw.push(((p >> 8) & 0xFF).reinterpret_as_int().to_byte())
      raw.push((p & 0xFF).reinterpret_as_int().to_byte())
    }
  }
  let table = crc_table()
  let out : Array[Byte] = []
  for b in [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A] {
    out.push(b.to_byte())
  }
  let ihdr : Array[Byte] = []
  push_u32_be(ihdr, img.width.reinterpret_as_uint())
  push_u32_be(ihdr, img.height.reinterpret_as_uint())
  ihdr.push(b'\x08')
  ihdr.push(b'\x06')
  ihdr.push(b'\x00')
  ihdr.push(b'\x00')
  ihdr.push(b'\x00')
  push_chunk(out, table, "IHDR", ihdr)
  push_chunk(out, table, "IDAT", zlib_stored(raw))
  push_chunk(out, table, "IEND", [])
  Bytes::from_array(out[:])
}
