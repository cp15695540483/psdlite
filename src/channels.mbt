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
  decode_channel_impl(payload, width, height, version, 1, 0)
}

///|
/// Decode a channel at an explicit sample width (1 for 8-bit, 2 for 16-bit).
/// 16-bit samples are read big-endian and shifted right by 8 to RGBA8.
pub fn decode_channel_depth(
  payload : Bytes,
  width : Int32,
  height : Int32,
  version : Int32,
  sample_width : Int32,
) -> ChannelData raise PsdError {
  decode_channel_impl(payload, width, height, version, sample_width, 0)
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
  decode_channel_impl(payload, width, height, version, 1, override_count_width)
}

///|
fn append_samples(
  raw : Bytes,
  sample_width : Int32,
  out : Array[Byte],
) -> Unit raise PsdError {
  if sample_width == 1 {
    for b in raw {
      out.push(b)
    }
  } else if sample_width == 2 {
    if raw.length() % 2 != 0 {
      raise InvalidValue("16-bit samples", raw.length())
    }
    let mut i = 0
    while i < raw.length() {
      out.push(raw[i])
      i = i + 2
    }
  } else {
    raise UnsupportedFeature("sample width=\{sample_width}")
  }
}

///|
fn decode_channel_impl(
  payload : Bytes,
  width : Int32,
  height : Int32,
  version : Int32,
  sample_width : Int32,
  override_count_width : Int32,
) -> ChannelData raise PsdError {
  let r = ByteReader::new(payload)
  let compression = r.read_u16()
  let samples : Array[Byte] = []
  let row_bytes = width * sample_width
  let expected_bytes = row_bytes * height
  if compression == 0 {
    let raw = r.read_bytes(expected_bytes)
    append_samples(raw, sample_width, samples)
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
      let encoded = r.peek(start, start + counts[row])
      let decoded = decode_rle_row(encoded, row_bytes, row)
      append_samples(Bytes::from_array(decoded), sample_width, samples)
      r.skip(counts[row])
    }
  } else if compression == 2 || compression == 3 {
    // R4 (docs/format-notes.md): zlib stream; compression 3 additionally
    // stores each row as horizontal deltas (TIFF Predictor 2), not PNG filters.
    let compressed = r.read_bytes(r.remaining())
    let raw = inflate_zlib(compressed, expected_bytes)
    if raw.length() != expected_bytes {
      raise InvalidValue("zip channel length", raw.length())
    }
    if compression == 2 {
      append_samples(raw, sample_width, samples)
    } else if sample_width == 2 {
      append_samples(
        Bytes::from_array(undo_prediction_16(raw, width, height)),
        2,
        samples,
      )
    } else {
      append_samples(
        Bytes::from_array(undo_prediction(raw, width, height)),
        1,
        samples,
      )
    }
  } else {
    raise InvalidValue("compression", 0)
  }
  { width, height, samples, }
}

///|
/// Undo TIFF Predictor 2 on big-endian 16-bit samples. Returns the
/// reconstructed big-endian byte stream.
fn undo_prediction_16(
  data : Bytes,
  width : Int32,
  height : Int32,
) -> Array[Byte] {
  let out : Array[Byte] = []
  for y in 0..<height {
    let mut previous = 0
    for x in 0..<width {
      let index = (y * width + x) * 2
      let value = ((data[index].to_int() << 8) | data[index + 1].to_int()) &
        0xFFFF
      let sum = (value + previous) & 0xFFFF
      out.push((sum >> 8).to_byte())
      out.push(sum.to_byte())
      previous = sum
    }
  }
  out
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
