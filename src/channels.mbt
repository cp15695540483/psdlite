///|
/// Decoded 8-bit samples of one channel, row-major.
pub struct ChannelData {
  width : Int32
  height : Int32
  samples : Array[Byte]
}

///|
/// R1 (docs/format-notes.md): row byte-count width used by PSB RLE channels.
const PSB_RLE_COUNT_BYTES : Int32 = 4

///|
fn rle_count_bytes(version : Int32, override_width : Int32) -> Int32 {
  if override_width > 0 {
    override_width
  } else if version == 2 {
    PSB_RLE_COUNT_BYTES
  } else {
    2
  }
}

///|
pub fn decode_channel(
  payload : Bytes,
  width : Int32,
  height : Int32,
  version : Int32,
) -> ChannelData raise PsdError {
  decode_channel_with(payload, width, height, version, 0)
}

///|
/// Decode a channel payload (starting with the 2-byte compression word).
/// `override_count_width` lets tests run the RLE path with both the PSD and
/// PSB row-count widths before R1 is frozen.
pub fn decode_channel_with(
  payload : Bytes,
  width : Int32,
  height : Int32,
  version : Int32,
  override_count_width : Int32,
) -> ChannelData raise PsdError {
  let r = ByteReader::new(payload)
  let compression = r.read_u16()
  let samples : Array[Byte] = []
  if compression == 0 {
    let expected = width * height
    let raw = r.read_bytes(expected)
    for b in raw {
      samples.push(b)
    }
  } else if compression == 1 {
    let count_width = rle_count_bytes(version, override_count_width)
    let counts : Array[Int32] = []
    let mut total = 0
    for _ in 0..<height {
      let c = if count_width == 2 { r.read_u16() } else { r.read_u32() }
      counts.push(c)
      total = total + c
    }
    // Some writers pad the channel block; accept trailing bytes, reject short data.
    if total > r.remaining() {
      raise InvalidValue("rle counts", r.pos)
    }
    for row in 0..<height {
      let start = r.pos
      let row_bytes = r.peek(start, start + counts[row])
      let row_data = decode_rle_row(row_bytes, width, row)
      for b in row_data {
        samples.push(b)
      }
      r.skip(counts[row])
    }
  } else if compression == 2 || compression == 3 {
    // R4 (docs/format-notes.md): zlib stream; compression 3 additionally
    // stores each row as horizontal deltas (TIFF Predictor 2), not PNG filters.
    let expected = width * height
    let compressed = r.read_bytes(r.remaining())
    let raw = inflate_zlib(compressed, expected)
    if raw.length() != expected {
      raise InvalidValue("zip channel length", raw.length())
    }
    if compression == 2 {
      for b in raw {
        samples.push(b)
      }
    } else {
      for b in undo_prediction(raw, width, height) {
        samples.push(b)
      }
    }
  } else {
    raise InvalidValue("compression", 0)
  }
  { width, height, samples, }
}

///|
fn decode_rle_row(
  row_bytes : Bytes,
  width : Int32,
  row_index : Int32,
) -> Array[Byte] raise PsdError {
  let r = ByteReader::new(row_bytes)
  let out : Array[Byte] = []
  while out.length() < width {
    if r.remaining() == 0 {
      raise InvalidValue("rle row", row_index)
    }
    let n = r.read_u8().reinterpret_as_int()
    if n == 128 {
      continue
    }
    if n <= 127 {
      let len = n + 1
      for _ in 0..<len {
        if out.length() >= width {
          raise InvalidValue("rle row", row_index)
        }
        out.push(r.read_u8().reinterpret_as_int().to_byte())
      }
    } else {
      let len = 257 - n
      let value = r.read_u8().reinterpret_as_int().to_byte()
      for _ in 0..<len {
        if out.length() >= width {
          raise InvalidValue("rle row", row_index)
        }
        out.push(value)
      }
    }
  }
  out
}
