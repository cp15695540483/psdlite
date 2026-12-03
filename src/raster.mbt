///|
/// RGBA8 raster, one `UInt` per pixel in `0xRRGGBBAA`, row major.
pub struct Rgba8Image {
  width : Int32
  height : Int32
  pixels : Array[UInt32]
}

///|
pub fn Rgba8Image::new(
  width : Int32,
  height : Int32,
  fill : UInt32,
) -> Rgba8Image {
  { width, height, pixels: Array::make(width * height, fill), }
}

///|
pub fn Rgba8Image::get(self : Rgba8Image, x : Int32, y : Int32) -> UInt32 {
  self.pixels[y * self.width + x]
}

///|
pub fn Rgba8Image::set(
  self : Rgba8Image,
  x : Int32,
  y : Int32,
  value : UInt32,
) -> Unit {
  self.pixels[y * self.width + x] = value
}

///|
pub fn rgba(r : Int32, g : Int32, b : Int32, a : Int32) -> UInt32 {
  let rr = (r & 0xFF).reinterpret_as_uint()
  let gg = (g & 0xFF).reinterpret_as_uint()
  let bb = (b & 0xFF).reinterpret_as_uint()
  let aa = (a & 0xFF).reinterpret_as_uint()
  (rr << 24) | (gg << 16) | ((bb << 8) | aa)
}

///|
/// Decode every channel of a layer once, keyed by channel id.
fn decode_layer_channels(
  layer : Layer,
  header : Header,
) -> Array[(Int32, ChannelData)] raise PsdError {
  let out : Array[(Int32, ChannelData)] = []
  let width = layer.rect.width()
  let height = layer.rect.height()
  if width <= 0 || height <= 0 {
    return out
  }
  for i in 0..<layer.channels.length() {
    let info = layer.channels[i]
    if info.id < -2 {
      continue
    }
    let payload = layer.channel_data[i]
    if payload.length() < 2 {
      continue
    }
    let mut cw = width
    let mut ch = height
    if info.id == -2 {
      match layer.mask() {
        Some(mask) => {
          cw = mask.rect().width()
          ch = mask.rect().height()
        }
        None => continue
      }
    }
    if cw <= 0 || ch <= 0 {
      continue
    }
    let decoded = decode_channel_depth(
      payload,
      cw,
      ch,
      header.version,
      header.depth / 8,
    )
    out.push((info.id, decoded))
  }
  out
}

///|
fn sample_at(data : ChannelData?, index : Int32, fallback : Int32) -> Int32 {
  match data {
    Some(d) =>
      if index < d.samples.length() {
        d.samples[index].to_int()
      } else {
        fallback
      }
    None => fallback
  }
}

///|
fn min_int(a : Int32, b : Int32) -> Int32 {
  if a < b {
    a
  } else {
    b
  }
}

///|
/// A rasterised layer plus the decoded mask channel, when the layer has one.
priv struct RasterizedLayer {
  image : Rgba8Image
  mask : ChannelData?
}

///|
/// Rasterise one layer into its own rectangle-sized RGBA8 image.
pub fn raster_layer(
  layer : Layer,
  header : Header,
  palette : Array[RGB8],
  warnings : Array[String],
) -> Rgba8Image raise PsdError {
  raster_layer_with_mask(layer, header, palette, warnings).image
}

///|
/// Rasterise a layer and decode its pixel mask into the same pass. The mask
/// channel is stored at the mask rectangle's dimensions, not the layer's.
fn raster_layer_with_mask(
  layer : Layer,
  header : Header,
  palette : Array[RGB8],
  warnings : Array[String],
) -> RasterizedLayer raise PsdError {
  header.check_pixels()
  let width = layer.rect.width()
  let height = layer.rect.height()
  if width <= 0 || height <= 0 {
    return { image: Rgba8Image::new(0, 0, 0), mask: None, }
  }
  let channels = decode_layer_channels(layer, header)
  let mut gray : ChannelData? = None
  let mut index_data : ChannelData? = None
  let mut red : ChannelData? = None
  let mut green : ChannelData? = None
  let mut blue : ChannelData? = None
  let mut black : ChannelData? = None
  let mut alpha : ChannelData? = None
  let mut mask_data : ChannelData? = None
  for pair in channels {
    let (id, data) = pair
    match id {
      0 =>
        if header.color_mode == 1 {
          gray = Some(data)
        } else {
          red = Some(data)
        }
      1 => green = Some(data)
      2 => blue = Some(data)
      3 => black = Some(data)
      -1 => alpha = Some(data)
      -2 => mask_data = Some(data)
      _ => ()
    }
  }
  if header.color_mode == 2 {
    index_data = red
  }
  if header.color_mode == 3 {
    match red {
      None => warnings.push("layer \{layer.name}: missing R channel")
      Some(_) => ()
    }
    match green {
      None => warnings.push("layer \{layer.name}: missing G channel")
      Some(_) => ()
    }
    match blue {
      None => warnings.push("layer \{layer.name}: missing B channel")
      Some(_) => ()
    }
  }
  let img = Rgba8Image::new(width, height, 0x000000FF)
  for y in 0..<height {
    for x in 0..<width {
      let i = y * width + x
      let mut r = 0
      let mut g = 0
      let mut b = 0
      let mut a = 255
      if header.color_mode == 3 {
        r = sample_at(red, i, 0)
        g = sample_at(green, i, 0)
        b = sample_at(blue, i, 0)
      } else if header.color_mode == 1 {
        let v = sample_at(gray, i, 0)
        r = v
        g = v
        b = v
      } else if header.color_mode == 2 {
        let idx = sample_at(index_data, i, 0)
        if idx < palette.length() {
          r = palette[idx].r
          g = palette[idx].g
          b = palette[idx].b
        }
      } else if header.color_mode == 4 {
        // PSD stores CMYK channels inverted: 0 means full ink. Convert back
        // to ink amounts, then use the plain arithmetic RGB formula.
        let c = 255 - sample_at(red, i, 0)
        let m = 255 - sample_at(green, i, 0)
        let y = 255 - sample_at(blue, i, 0)
        let k = 255 - sample_at(black, i, 0)
        r = 255 - min_int(c + k, 255)
        g = 255 - min_int(m + k, 255)
        b = 255 - min_int(y + k, 255)
      }
      match alpha {
        Some(_) => a = sample_at(alpha, i, 255)
        None => ()
      }
      img.set(x, y, rgba(r, g, b, a))
    }
  }
  { image: img, mask: mask_data, }
}
