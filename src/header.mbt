///|
/// File header fields, plus the human readable colour mode name.
pub struct Header {
  version : Int32
  channels : Int32
  width : Int32
  height : Int32
  depth : Int32
  color_mode : Int32
  color_mode_name : String
}

///|
pub fn color_mode_name(mode : Int32) -> String {
  match mode {
    0 => "Bitmap"
    1 => "Grayscale"
    2 => "Indexed"
    3 => "RGB"
    4 => "CMYK"
    7 => "Multichannel"
    8 => "Duotone"
    9 => "Lab"
    _ => "Unknown"
  }
}

///|
/// Parse the 26-byte (PSD) or 34-byte (PSB) file header.
pub fn parse_header(r : ByteReader) -> Header raise PsdError {
  let sig = r.read_string4()
  if sig != "8BPS" {
    raise BadSignature(sig)
  }
  let version = r.read_u16()
  if version != 1 && version != 2 {
    raise UnsupportedVersion(version)
  }
  for _ in 0..<6 {
    let v = r.read_u8()
    if v != 0 {
      raise InvalidValue("reserved", 6)
    }
  }
  let channels = r.read_u16()
  if channels < 1 || channels > 56 {
    raise InvalidValue("channels", channels)
  }
  let height = if version == 1 { r.read_u32() } else { r.read_u64().to_int() }
  let width = if version == 1 { r.read_u32() } else { r.read_u64().to_int() }
  let depth = r.read_u16()
  if depth != 1 && depth != 8 && depth != 16 && depth != 32 {
    raise InvalidValue("depth", depth)
  }
  let color_mode = r.read_u16()
  {
    version,
    channels,
    width,
    height,
    depth,
    color_mode,
    color_mode_name: color_mode_name(color_mode),
  }
}

///|
/// Pixel APIs support 8/16-bit RGB, Grayscale, Indexed and CMYK. The 16-bit
/// path normalises samples to 8 bit on decode; CMYK uses a plain arithmetic
/// conversion, not ICC colour management.
pub fn Header::check_pixels(self : Header) -> Unit raise PsdError {
  if self.depth != 8 && self.depth != 16 {
    raise UnsupportedFeature("depth=\{self.depth}")
  }
  if self.color_mode != 1 &&
    self.color_mode != 2 &&
    self.color_mode != 3 &&
    self.color_mode != 4 {
    raise UnsupportedFeature("color mode=\{self.color_mode_name}")
  }
}
