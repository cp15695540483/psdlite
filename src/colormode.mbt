///|
/// One palette entry (Indexed colour mode).
pub struct RGB8 {
  r : Int32
  g : Int32
  b : Int32
}

///|
/// Colour Mode Data Section: raw bytes plus the optional palette.
pub struct ColorModeData {
  raw : Bytes
  palette : Array[RGB8]
}

///|
pub fn parse_color_mode_data(
  r : ByteReader,
  color_mode : Int32,
) -> ColorModeData raise PsdError {
  parse_color_mode_data_with_warnings(r, color_mode, [])
}

///|
/// PSD stores an indexed palette as three 256-byte planes (all R, all G, all
/// B), not interleaved RGB triples. A short palette is zero-padded and
/// reported instead of indexing past the section.
pub fn parse_color_mode_data_with_warnings(
  r : ByteReader,
  color_mode : Int32,
  warnings : Array[String],
) -> ColorModeData raise PsdError {
  let length = r.read_u32()
  let raw = r.read_bytes(length)
  let palette = []
  if color_mode == 2 {
    if length < 768 {
      warnings.push("indexed palette: \{length} bytes, padded to 768")
    }
    let padded : Array[Byte] = []
    for i in 0..<768 {
      if i < raw.length() {
        padded.push(raw[i])
      } else {
        padded.push(b'\x00')
      }
    }
    for i in 0..<256 {
      palette.push({
        r: padded[i].to_int(),
        g: padded[256 + i].to_int(),
        b: padded[512 + i].to_int(),
      })
    }
  }
  { raw, palette, }
}
