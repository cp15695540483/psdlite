///|
/// Options for layer compositing.
pub struct CompositeOptions {
  background : UInt32
  background_set : Bool
  respect_visibility : Bool
  respect_clipping : Bool
  only_layer_ids : Array[Int32]
}

///|
pub fn CompositeOptions::default() -> CompositeOptions {
  {
    background: 0x00000000,
    background_set: false,
    respect_visibility: true,
    respect_clipping: true,
    only_layer_ids: [],
  }
}

///|
/// Builder for other packages (struct literals are package-private).
pub fn CompositeOptions::make(
  background : UInt32,
  respect_visibility : Bool,
  respect_clipping : Bool,
) -> CompositeOptions {
  {
    background,
    background_set: true,
    respect_visibility,
    respect_clipping,
    only_layer_ids: [],
  }
}

///|
/// Let `PsdFile::composite` pick the canvas background from the document:
/// transparent white when an enabled layer mask can expose the backdrop,
/// otherwise transparent when the image carries an alpha channel and opaque
/// black otherwise.
pub fn CompositeOptions::auto(
  respect_visibility : Bool,
  respect_clipping : Bool,
) -> CompositeOptions {
  {
    background: 0x00000000,
    background_set: false,
    respect_visibility,
    respect_clipping,
    only_layer_ids: [],
  }
}

///|
/// The eight blend modes implemented in v1; every other key falls back to
/// normal.
pub fn blend_key_supported(key : String) -> Bool {
  match key {
    "norm" | "mul " | "scrn" | "over" | "dark" | "lite" | "diff" | "lddg" =>
      true
    _ => false
  }
}

///|
fn blend_channel(key : String, cb : Double, cs : Double) -> Double {
  match key {
    "mul " => cb * cs
    "scrn" => cb + cs - cb * cs
    "over" =>
      if cb <= 0.5 {
        2.0 * cb * cs
      } else {
        1.0 - 2.0 * (1.0 - cb) * (1.0 - cs)
      }
    "dark" => if cb < cs { cb } else { cs }
    "lite" => if cb > cs { cb } else { cs }
    "diff" => if cb > cs { cb - cs } else { cs - cb }
    "lddg" => if cb + cs > 1.0 { 1.0 } else { cb + cs }
    _ => cs
  }
}

///|
fn clamp_u8(v : Double) -> Int32 {
  let x = (v * 255.0).round().to_int()
  if x < 0 {
    0
  } else if x > 255 {
    255
  } else {
    x
  }
}

///|
fn composite_pixel(
  dst : UInt32,
  src : UInt32,
  opacity : Int32,
  key : String,
  clip_alpha : Double,
) -> UInt32 {
  let da = (dst & 0xFF).reinterpret_as_int().to_double() / 255.0
  let dr = ((dst >> 24) & 0xFF).reinterpret_as_int().to_double() / 255.0
  let dg = ((dst >> 16) & 0xFF).reinterpret_as_int().to_double() / 255.0
  let db = ((dst >> 8) & 0xFF).reinterpret_as_int().to_double() / 255.0
  let sa0 = (src & 0xFF).reinterpret_as_int().to_double() / 255.0
  let sr = ((src >> 24) & 0xFF).reinterpret_as_int().to_double() / 255.0
  let sg = ((src >> 16) & 0xFF).reinterpret_as_int().to_double() / 255.0
  let sb = ((src >> 8) & 0xFF).reinterpret_as_int().to_double() / 255.0
  let sa = sa0 * (opacity.to_double() / 255.0) * clip_alpha
  if sa <= 0.0 {
    // A fully transparent source must leave the destination untouched,
    // including the RGB values of a transparent backdrop.
    return dst
  }
  let ad = da
  let ao = sa + ad * (1.0 - sa)
  let cr = mix(dr, sr, ad, sa, ao, key)
  let cg = mix(dg, sg, ad, sa, ao, key)
  let cb = mix(db, sb, ad, sa, ao, key)
  let a = clamp_u8(ao)
  let r = clamp_u8(cr)
  let g = clamp_u8(cg)
  let b = clamp_u8(cb)
  rgba(r, g, b, a)
}

///|
fn mix(
  cd : Double,
  cs : Double,
  ad : Double,
  as_ : Double,
  ao : Double,
  key : String,
) -> Double {
  let beauty = blend_channel(key, cd, cs)
  let cs2 = (1.0 - ad) * cs + ad * beauty
  if ao == 0.0 {
    0.0
  } else {
    (as_ * cs2 + (1.0 - as_) * ad * cd) / ao
  }
}

///|
/// Sample a layer's pixel mask at canvas coordinates. Pixels outside the mask
/// rectangle use `LayerMask::default_color`; bit 2 of the flags inverts the
/// stored samples. A missing or disabled mask contributes a factor of 1.0.
fn mask_alpha(
  layer : Layer,
  mask_data : ChannelData?,
  cx : Int32,
  cy : Int32,
) -> Double {
  let mask = match layer.mask() {
    Some(m) => m
    None => return 1.0
  }
  if !mask.enabled() {
    return 1.0
  }
  let data = match mask_data {
    Some(d) => d
    None => return 1.0
  }
  let mx = cx - mask.rect().left
  let my = cy - mask.rect().top
  let value = if mx >= 0 && mx < data.width && my >= 0 && my < data.height {
    data.samples[my * data.width + mx].to_int()
  } else {
    mask.default_color()
  }
  let clamped = if value < 0 { 0 } else if value > 255 { 255 } else { value }
  let final_value = if (mask.flags() & 0x04) != 0 {
    255 - clamped
  } else {
    clamped
  }
  final_value.to_double() / 255.0
}

///|
/// Composite all layers onto the canvas. Layer records are stored bottom-most
/// first, so pixels are accumulated from the first entry upwards.
pub fn composite_layers(
  layers : Array[Layer],
  header : Header,
  palette : Array[RGB8],
  opts : CompositeOptions,
  warnings : Array[String],
) -> Rgba8Image raise PsdError {
  header.check_pixels()
  let width = header.width
  let height = header.height
  if width <= 0 || height <= 0 {
    raise InvalidValue("canvas", 0)
  }
  let canvas = Rgba8Image::new(width, height, opts.background)
  let base_mask : Array[Int32] = Array::make(width * height, 255)
  let mut has_base = false
  let warned_keys : Array[String] = []
  for i in 0..<layers.length() {
    let layer = layers[i]
    if layer.channels.length() == 0 {
      continue
    }
    if opts.respect_visibility && !layer.visible {
      continue
    }
    if opts.only_layer_ids.length() > 0 &&
      !opts.only_layer_ids.contains(layer.id) {
      continue
    }
    let key = layer.blend_key
    let mut effective_key = key
    if !blend_key_supported(key) {
      if !warned_keys.contains(key) {
        warned_keys.push(key)
        warnings.push("unsupported blend key '\{key}' -> norm")
      }
      effective_key = "norm"
    }
    let raster = raster_layer_with_mask(layer, header, palette, warnings)
    let img = raster.image
    if img.width <= 0 || img.height <= 0 {
      continue
    }
    let clipping = opts.respect_clipping && layer.clipping == 1 && has_base
    for y in 0..<img.height {
      let cy = layer.rect.top + y
      if cy < 0 || cy >= height {
        continue
      }
      for x in 0..<img.width {
        let cx = layer.rect.left + x
        if cx < 0 || cx >= width {
          continue
        }
        let clip_alpha = if clipping {
          base_mask[cy * width + cx].to_double() / 255.0
        } else {
          1.0
        }
        let alpha_factor = clip_alpha * mask_alpha(layer, raster.mask, cx, cy)
        let src = img.get(x, y)
        let dst = canvas.get(cx, cy)
        canvas.set(
          cx,
          cy,
          composite_pixel(dst, src, layer.opacity, effective_key, alpha_factor),
        )
      }
    }
    if layer.clipping != 1 {
      for y in 0..<img.height {
        let cy = layer.rect.top + y
        if cy < 0 || cy >= height {
          continue
        }
        for x in 0..<img.width {
          let cx = layer.rect.left + x
          if cx < 0 || cx >= width {
            continue
          }
          let factor = mask_alpha(layer, raster.mask, cx, cy)
          let a = (img.get(x, y) & 0xFF).reinterpret_as_int().to_double()
          base_mask[cy * width + cx] = (a * factor).round().to_int()
        }
      }
      has_base = true
    }
  }
  canvas
}
