///|
/// Big-endian byte reader shared by every section parser.
pub struct ByteReader {
  data : Bytes
  mut pos : Int32
  mut limit : Int32
  /// Saved outer limits for nested sections.
  limits : Array[Int32]
}

///|
pub fn ByteReader::new(data : Bytes) -> ByteReader {
  { data, pos: 0, limit: data.length(), limits: [], }
}

///|
pub fn ByteReader::remaining(self : ByteReader) -> Int32 {
  self.limit - self.pos
}

///|
fn ByteReader::require(self : ByteReader, n : Int32) -> Unit raise PsdError {
  if n < 0 || self.pos + n > self.limit {
    raise Truncated(self.pos)
  }
}

///|
/// Jump to an absolute offset inside the current limit (used to resync after
/// a malformed section entry).
fn ByteReader::seek_to(
  self : ByteReader,
  target : Int32,
) -> Unit raise PsdError {
  if target < self.pos || target > self.limit {
    raise InvalidValue("seek", target)
  }
  self.pos = target
}

///|
/// Enter a nested section of `n` bytes. The previous limit is pushed.
pub fn ByteReader::set_limit(
  self : ByteReader,
  n : Int32,
) -> Unit raise PsdError {
  self.require(n)
  self.limits.push(self.limit)
  self.limit = self.pos + n
}

///|
/// Leave a nested section. Caller must be back inside the outer bound.
pub fn ByteReader::restore_limit(self : ByteReader) -> Unit raise PsdError {
  if self.limits.length() == 0 {
    raise InvalidValue("limit stack", self.pos)
  }
  let outer = match self.limits.pop() {
    Some(v) => v
    None => raise InvalidValue("limit stack", self.pos)
  }
  if self.pos > outer {
    self.pos = outer
  }
  self.limit = outer
}

///|
pub fn ByteReader::read_u8(self : ByteReader) -> UInt32 raise PsdError {
  self.require(1)
  let v = self.data[self.pos].to_uint()
  self.pos = self.pos + 1
  v
}

///|
pub fn ByteReader::read_u16(self : ByteReader) -> Int32 raise PsdError {
  self.require(2)
  let v = (self.data[self.pos].to_int() << 8) | self.data[self.pos + 1].to_int()
  self.pos = self.pos + 2
  v
}

///|
pub fn ByteReader::read_i16(self : ByteReader) -> Int32 raise PsdError {
  let v = self.read_u16()
  if v >= 0x8000 {
    v - 0x10000
  } else {
    v
  }
}

///|
pub fn ByteReader::read_u32(self : ByteReader) -> Int32 raise PsdError {
  let hi = self.read_u16().to_int64()
  let lo = self.read_u16().to_int64()
  let v = (hi << 16) | lo
  if v > 2147483647L {
    raise InvalidValue("u32", self.pos)
  }
  v.to_int()
}

///|
pub fn ByteReader::read_i32(self : ByteReader) -> Int32 raise PsdError {
  let hi = self.read_u16().to_int64()
  let lo = self.read_u16().to_int64()
  let v = (hi << 16) | lo
  if v >= 2147483648L {
    (v - 4294967296L).to_int()
  } else {
    v.to_int()
  }
}

///|
fn ByteReader::read_u32_bits(self : ByteReader) -> Int64 raise PsdError {
  let hi = self.read_u16().to_int64()
  let lo = self.read_u16().to_int64()
  (hi << 16) | lo
}

///|
pub fn ByteReader::read_u64(self : ByteReader) -> Int64 raise PsdError {
  let hi = self.read_u32_bits()
  let lo = self.read_u32_bits()
  (hi << 32) | lo
}

///|
/// Read a signed 64-bit value and narrow it to Int32. PSB stores rectangle
/// coordinates as 8-byte integers; values outside Int32 cannot describe a
/// pixel rect and are rejected.
pub fn ByteReader::read_i64_to_i32(self : ByteReader) -> Int32 raise PsdError {
  let v = self.read_u64()
  if v < -2147483648L || v > 2147483647L {
    raise InvalidValue("i64", self.pos)
  }
  v.to_int()
}

///|
pub fn ByteReader::read_fixed_16_16(self : ByteReader) -> Double raise PsdError {
  self.read_i32().to_double() / 65536.0
}

///|
pub fn ByteReader::read_string4(self : ByteReader) -> String raise PsdError {
  self.require(4)
  let sb = StringBuilder::StringBuilder()
  for i in 0..<4 {
    sb.write_char(self.data[self.pos + i].to_char())
  }
  self.pos = self.pos + 4
  sb.to_string()
}

///|
/// Pascal string: length byte + content, then padding so that the total
/// length (length byte included) is a multiple of `align`.
pub fn ByteReader::read_pascal_string_padded(
  self : ByteReader,
  align : Int32,
) -> String raise PsdError {
  let n = self.read_u8().reinterpret_as_int()
  self.require(n)
  let sb = StringBuilder::StringBuilder()
  for i in 0..<n {
    sb.write_char(self.data[self.pos + i].to_char())
  }
  self.pos = self.pos + n
  let total = n + 1
  let pad = (align - total % align) % align
  self.skip(pad)
  sb.to_string()
}

///|
pub fn ByteReader::read_bytes(
  self : ByteReader,
  n : Int32,
) -> Bytes raise PsdError {
  self.require(n)
  let start = self.pos
  self.pos = self.pos + n
  self.data.clamped_view(start~, end=self.pos).to_owned()
}

///|
pub fn ByteReader::skip(self : ByteReader, n : Int32) -> Unit raise PsdError {
  self.require(n)
  self.pos = self.pos + n
}

///|
/// Read bytes from `start` up to `end` of the current limit without moving.
pub fn ByteReader::peek(
  self : ByteReader,
  start : Int32,
  end : Int32,
) -> Bytes raise PsdError {
  if start < self.pos || end > self.limit || end < start {
    raise InvalidValue("peek", start)
  }
  self.data.clamped_view(start~, end~).to_owned()
}
