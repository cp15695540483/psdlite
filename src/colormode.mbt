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
  let length = r.read_u32()
  let raw = r.read_bytes(length)
  let palette = []
  if color_mode == 2 {
    let entries = length / 3
    for i in 0..<entries {
      palette.push({
        r: raw[3 * i].to_int(),
        g: raw[3 * i + 1].to_int(),
        b: raw[3 * i + 2].to_int(),
      })
    }
  }
  { raw, palette, }
}
