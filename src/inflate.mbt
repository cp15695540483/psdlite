/// Deflate (RFC 1951) and zlib (RFC 1950) decoder used for ZIP-compressed
/// PSD channels and merged image data. See docs/format-notes.md R4.
///
/// Bit order is LSB-first, as defined by RFC 1951. Huffman codes are built
/// into a direct lookup table indexed by the next `max_bits` bits.

///|
priv struct BitReader {
  data : Bytes
  mut pos : Int32
  mut buf : UInt32
  mut count : Int32
}

///|
fn BitReader::new(data : Bytes) -> BitReader {
  { data, pos: 0, buf: 0, count: 0, }
}

///|
/// Pull whole bytes into the bit buffer. Bits past the end of `data` read as
/// zero, which is what a deflate stream expects for the final symbol.
fn BitReader::fill(self : BitReader) -> Unit {
  while self.count <= 24 && self.pos < self.data.length() {
    let byte = self.data[self.pos].to_int().reinterpret_as_uint()
    self.buf = self.buf | (byte << self.count)
    self.pos = self.pos + 1
    self.count = self.count + 8
  }
}

///|
fn BitReader::peek(self : BitReader, n : Int32) -> UInt32 {
  self.fill()
  let mask = if n >= 32 { 0xFFFFFFFFU } else { (1U << n) - 1U }
  self.buf & mask
}

///|
fn BitReader::drop(self : BitReader, n : Int32) -> Unit {
  self.buf = self.buf >> n
  self.count = self.count - n
}

///|
fn BitReader::read_bits(self : BitReader, n : Int32) -> Int32 raise PsdError {
  self.fill()
  if self.count < n {
    raise Truncated(self.pos)
  }
  let value = self.peek(n).reinterpret_as_int()
  self.drop(n)
  value
}

///|
fn BitReader::align_byte(self : BitReader) -> Unit {
  self.drop(self.count % 8)
}

///|
fn BitReader::read_u16_le(self : BitReader) -> Int32 raise PsdError {
  let lo = self.read_bits(8)
  let hi = self.read_bits(8)
  lo | (hi << 8)
}

///|
let length_base : Array[Int32] = [
  3, 4, 5, 6, 7, 8, 9, 10, 11, 13, 15, 17, 19, 23, 27, 31, 35, 43, 51, 59, 67, 83,
  99, 115, 131, 163, 195, 227, 258,
]

///|
let length_extra : Array[Int32] = [
  0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 2, 2, 3, 3, 3, 3, 4, 4, 4, 4, 5, 5, 5,
  5, 0,
]

///|
let distance_base : Array[Int32] = [
  1, 2, 3, 4, 5, 7, 9, 13, 17, 25, 33, 49, 65, 97, 129, 193, 257, 385, 513, 769,
  1025, 1537, 2049, 3073, 4097, 6145, 8193, 12289, 16385, 24577,
]

///|
let distance_extra : Array[Int32] = [
  0, 0, 0, 0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7, 8, 8, 9, 9, 10, 10, 11, 11,
  12, 12, 13, 13,
]

///|
let code_length_order : Array[Int32] = [
  16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15,
]

///|
priv struct Huffman {
  bits : Int32
  table : Array[Int32]
}

///|
fn reverse_bits(value : Int32, n : Int32) -> Int32 {
  let mut out = 0
  let mut v = value
  for _ in 0..<n {
    out = (out << 1) | (v & 1)
    v = v >> 1
  }
  out
}

///|
/// Build a canonical Huffman lookup table from per-symbol code lengths.
/// Over-subscribed lengths are rejected; incomplete trees are accepted because
/// deflate allows a single distance code.
fn Huffman::build(lengths : Array[Int32]) -> Huffman raise PsdError {
  let mut max_bits = 0
  for len in lengths {
    if len > max_bits {
      max_bits = len
    }
  }
  if max_bits == 0 {
    return { bits: 1, table: Array::make(2, 0), }
  }
  if max_bits > 15 {
    raise InvalidValue("huffman length", max_bits)
  }
  let counts : Array[Int32] = Array::make(16, 0)
  for len in lengths {
    if len > 0 {
      counts[len] = counts[len] + 1
    }
  }
  let mut left = 1
  for len in 1..<16 {
    left = left * 2 - counts[len]
    if left < 0 {
      raise InvalidValue("huffman lengths", len)
    }
  }
  let next_code : Array[Int32] = Array::make(16, 0)
  let mut code = 0
  for len in 1..<16 {
    code = (code + counts[len - 1]) << 1
    next_code[len] = code
  }
  let size = 1 << max_bits
  let table : Array[Int32] = Array::make(size, 0)
  for sym in 0..<lengths.length() {
    let len = lengths[sym]
    if len == 0 {
      continue
    }
    let c = next_code[len]
    next_code[len] = c + 1
    let mut index = reverse_bits(c, len)
    let stride = 1 << len
    while index < size {
      table[index] = sym * 16 + len
      index = index + stride
    }
  }
  { bits: max_bits, table, }
}

///|
fn Huffman::decode(self : Huffman, r : BitReader) -> Int32 raise PsdError {
  r.fill()
  let available = if r.count < self.bits { r.count } else { self.bits }
  if available == 0 {
    raise Truncated(r.pos)
  }
  let mask = (1 << available) - 1
  let entry = self.table[(r.buf & mask.reinterpret_as_uint()).reinterpret_as_int()]
  let len = entry & 0xF
  if len == 0 {
    raise InvalidValue("huffman code", r.pos)
  }
  if len > available {
    raise Truncated(r.pos)
  }
  r.drop(len)
  entry >> 4
}

///|
fn fixed_literal_tree() -> Huffman raise PsdError {
  let lengths : Array[Int32] = Array::make(288, 0)
  for i in 0..<144 {
    lengths[i] = 8
  }
  for i in 144..<256 {
    lengths[i] = 9
  }
  for i in 256..<280 {
    lengths[i] = 7
  }
  for i in 280..<288 {
    lengths[i] = 8
  }
  Huffman::build(lengths)
}

///|
fn fixed_distance_tree() -> Huffman raise PsdError {
  let lengths : Array[Int32] = Array::make(32, 5)
  Huffman::build(lengths)
}

///|
fn read_dynamic_trees(r : BitReader) -> (Huffman, Huffman) raise PsdError {
  let hlit = r.read_bits(5) + 257
  let hdist = r.read_bits(5) + 1
  let hclen = r.read_bits(4) + 4
  let cl_lengths : Array[Int32] = Array::make(19, 0)
  for i in 0..<hclen {
    cl_lengths[code_length_order[i]] = r.read_bits(3)
  }
  let cl_tree = Huffman::build(cl_lengths)
  let total = hlit + hdist
  let lengths : Array[Int32] = []
  while lengths.length() < total {
    let sym = cl_tree.decode(r)
    if sym < 16 {
      lengths.push(sym)
    } else if sym == 16 {
      if lengths.length() == 0 {
        raise InvalidValue("code length repeat", 0)
      }
      let previous = lengths[lengths.length() - 1]
      let repeat = 3 + r.read_bits(2)
      for _ in 0..<repeat {
        lengths.push(previous)
      }
    } else if sym == 17 {
      let repeat = 3 + r.read_bits(3)
      for _ in 0..<repeat {
        lengths.push(0)
      }
    } else if sym == 18 {
      let repeat = 11 + r.read_bits(7)
      for _ in 0..<repeat {
        lengths.push(0)
      }
    } else {
      raise InvalidValue("code length symbol", sym)
    }
    if lengths.length() > total {
      raise InvalidValue("code length overflow", lengths.length())
    }
  }
  let lit_lengths : Array[Int32] = Array::make(hlit, 0)
  for i in 0..<hlit {
    lit_lengths[i] = lengths[i]
  }
  if lit_lengths[256] == 0 {
    raise InvalidValue("missing end of block", 256)
  }
  let dist_lengths : Array[Int32] = Array::make(hdist, 0)
  for i in 0..<hdist {
    dist_lengths[i] = lengths[hlit + i]
  }
  (Huffman::build(lit_lengths), Huffman::build(dist_lengths))
}

///|
fn inflate_block(
  r : BitReader,
  literal : Huffman,
  distance : Huffman,
  out : Array[Byte],
  max_out : Int32,
) -> Unit raise PsdError {
  while true {
    let sym = literal.decode(r)
    if sym < 256 {
      if out.length() >= max_out {
        raise InvalidValue("inflate output", out.length())
      }
      out.push(sym.to_byte())
    } else if sym == 256 {
      return
    } else {
      let index = sym - 257
      if index >= length_base.length() {
        raise InvalidValue("length symbol", sym)
      }
      let length = length_base[index] + r.read_bits(length_extra[index])
      let dsym = distance.decode(r)
      if dsym >= distance_base.length() {
        raise InvalidValue("distance symbol", dsym)
      }
      let dist = distance_base[dsym] + r.read_bits(distance_extra[dsym])
      if dist > out.length() {
        raise InvalidValue("distance", dist)
      }
      if out.length() + length > max_out {
        raise InvalidValue("inflate output", out.length())
      }
      let start = out.length() - dist
      for i in 0..<length {
        let value = out[start + i]
        out.push(value)
      }
    }
  }
}

///|
/// Decompress a zlib stream, refusing to produce more than `max_out` bytes.
/// The trailing Adler-32 is not verified; a short stream is reported instead.
fn inflate_zlib(data : Bytes, max_out : Int32) -> Bytes raise PsdError {
  if data.length() < 2 {
    raise Truncated(data.length())
  }
  let cmf = data[0].to_int()
  let flg = data[1].to_int()
  if (cmf & 0x0F) != 8 {
    raise InvalidValue("zlib compression method", 0)
  }
  if ((cmf << 8) | flg) % 31 != 0 {
    raise InvalidValue("zlib header", 1)
  }
  if (flg & 0x20) != 0 {
    raise UnsupportedFeature("zlib preset dictionary")
  }
  let body = data.clamped_view(start=2, end=data.length()).to_owned()
  let r = BitReader::new(body)
  let out : Array[Byte] = []
  let mut is_last = false
  while !is_last {
    if r.pos >= body.length() && r.count == 0 {
      raise Truncated(body.length())
    }
    is_last = r.read_bits(1) == 1
    let block_type = r.read_bits(2)
    if block_type == 0 {
      r.align_byte()
      let length = r.read_u16_le()
      let complement = r.read_u16_le()
      if (length ^ 0xFFFF) != complement {
        raise InvalidValue("stored block length", r.pos)
      }
      for _ in 0..<length {
        if out.length() >= max_out {
          raise InvalidValue("inflate output", out.length())
        }
        out.push(r.read_bits(8).to_byte())
      }
    } else if block_type == 1 {
      inflate_block(
        r,
        fixed_literal_tree(),
        fixed_distance_tree(),
        out,
        max_out,
      )
    } else if block_type == 2 {
      let (literal, distance) = read_dynamic_trees(r)
      inflate_block(r, literal, distance, out, max_out)
    } else {
      raise InvalidValue("deflate block type", block_type)
    }
  }
  Bytes::from_array(out)
}

///|
/// Undo the horizontal delta used by ZIP-with-prediction (TIFF Predictor 2):
/// every row is stored as the difference to its left neighbour, so decoding is
/// a running sum per row. PSD does **not** use PNG filter bytes here.
fn undo_prediction(data : Bytes, width : Int32, height : Int32) -> Array[Byte] {
  let out : Array[Byte] = []
  for y in 0..<height {
    let mut previous = 0
    for x in 0..<width {
      let index = y * width + x
      let value = (data[index].to_int() + previous) & 0xFF
      out.push(value.to_byte())
      previous = value
    }
  }
  out
}
