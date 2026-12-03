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
    "norm"
    | "mul "
    | "scrn"
    | "over"
    | "dark"
    | "lite"
    | "diff"
    | "lddg"
    | "diss"
    | "idiv"
    | "lbrn"
    | "dkCl"
    | "div "
    | "lgCl"
    | "sLit"
    | "hLit"
    | "vLit"
    | "lLit"
    | "pLit"
    | "hMix"
    | "smud"
    | "fsub"
    | "fdiv"
    | "hue "
    | "sat "
    | "colr"
    | "lum "
    | "pass" => true
    _ => false
  }
}

///|
fn min_01(v : Double) -> Double {
  if v < 0.0 {
    0.0
  } else if v > 1.0 {
    1.0
  } else {
    v
  }
}

///|
fn max_00(v : Double) -> Double {
  if v < 0.0 {
    0.0
  } else {
    v
  }
}

///|
/// Separable blend functions following the PSD four-character keys. DISSOLVE
/// (`diss`) is a stochastic scatter that only differs from normal when the
/// opacity is below 255; this build treats it as normal rather than guessing
/// a deterministic approximation.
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
    "dkCl" => if cb < cs { cb } else { cs }
    "lgCl" => if cb > cs { cb } else { cs }
    "diff" => if cb > cs { cb - cs } else { cs - cb }
    "lddg" => min_01(cb + cs)
    "lbrn" => max_00(cb + cs - 1.0)
    "idiv" => if cs <= 0.0 { 0.0 } else { 1.0 - min_01((1.0 - cb) / cs) }
    "div " => if cs >= 1.0 { 1.0 } else { min_01(cb / (1.0 - cs)) }
    "hLit" =>
      if cs < 0.5 {
        2.0 * cb * cs
      } else {
        1.0 - 2.0 * (1.0 - cb) * (1.0 - cs)
      }
    "sLit" =>
      if cs < 0.5 {
        cb - (1.0 - 2.0 * cs) * cb * (1.0 - cb)
      } else {
        cb + (2.0 * cs - 1.0) * (cb.sqrt() - cb)
      }
    "vLit" =>
      if cs < 0.5 {
        if cs <= 0.0 {
          0.0
        } else {
          1.0 - min_01((1.0 - cb) / (2.0 * cs))
        }
      } else if cs >= 1.0 {
        1.0
      } else {
        min_01(cb / (2.0 - 2.0 * cs))
      }
    "lLit" =>
      if cs < 0.5 {
        max_00(cb + 2.0 * cs - 1.0)
      } else {
        min_01(cb + 2.0 * cs - 1.0)
      }
    "pLit" =>
      if cs < 0.5 {
        if cb < 2.0 * cs {
          cb
        } else {
          2.0 * cs
        }
      } else if cb > 2.0 * cs - 1.0 {
        cb
      } else {
        2.0 * cs - 1.0
      }
    "hMix" => if cb <= 1.0 - cs { 0.0 } else { 1.0 }
    "smud" => cb + cs - 2.0 * cb * cs
    "fsub" => max_00(cb - cs)
    "fdiv" => if cs <= 0.0 { 0.0 } else { min_01(cb / cs) }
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
fn is_nonseparable(key : String) -> Bool {
  match key {
    "colr" | "lum " | "hue " => true
    _ => false
  }
}

///|
fn to_hsl(r : Double, g : Double, b : Double) -> (Double, Double, Double) {
  let max_v = if r > g {
    if r > b {
      r
    } else {
      b
    }
  } else if g > b {
    g
  } else {
    b
  }
  let min_v = if r < g {
    if r < b {
      r
    } else {
      b
    }
  } else if g < b {
    g
  } else {
    b
  }
  let l = (max_v + min_v) / 2.0
  if max_v == min_v {
    return (0.0, 0.0, l)
  }
  let d = max_v - min_v
  let s = if l > 0.5 { d / (2.0 - max_v - min_v) } else { d / (max_v + min_v) }
  let add_hue = if g < b { 6.0 } else { 0.0 }
  let h = if max_v == r {
    (g - b) / d + add_hue
  } else if max_v == g {
    (b - r) / d + 2.0
  } else {
    (r - g) / d + 4.0
  }
  (h / 6.0, s, l)
}

///|
fn hue_to_rgb(p : Double, q : Double, t : Double) -> Double {
  let mut t = t
  if t < 0.0 {
    t = t + 1.0
  } else if t > 1.0 {
    t = t - 1.0
  }
  if t < 1.0 / 6.0 {
    return p + (q - p) * 6.0 * t
  }
  if t < 1.0 / 2.0 {
    return q
  }
  if t < 2.0 / 3.0 {
    return p + (q - p) * (2.0 / 3.0 - t) * 6.0
  }
  return p
}

///|
fn from_hsl(h : Double, s : Double, l : Double) -> (Double, Double, Double) {
  if s == 0.0 {
    return (l, l, l)
  }
  let q = if l < 0.5 { l * (1.0 + s) } else { l + s - l * s }
  let p = 2.0 * l - q
  (
    hue_to_rgb(p, q, h + 1.0 / 3.0),
    hue_to_rgb(p, q, h),
    hue_to_rgb(p, q, h - 1.0 / 3.0),
  )
}

///|
fn nonseparable_beauty(
  key : String,
  dr : Double,
  dg : Double,
  db : Double,
  sr : Double,
  sg : Double,
  sb : Double,
) -> (Double, Double, Double) {
  match key {
    "hue " => {
      let (_, sd, ld) = to_hsl(dr, dg, db)
      let (hs, _, _) = to_hsl(sr, sg, sb)
      from_hsl(hs, sd, ld)
    }
    "sat " => {
      let (hd, _, ld) = to_hsl(dr, dg, db)
      let (_, ss, _) = to_hsl(sr, sg, sb)
      from_hsl(hd, ss, ld)
    }
    "colr" => {
      let (_, _, ld) = to_hsl(dr, dg, db)
      let (hs, ss, _) = to_hsl(sr, sg, sb)
      from_hsl(hs, ss, ld)
    }
    "lum " => {
      let (hd, sd, _) = to_hsl(dr, dg, db)
      let (_, _, ls) = to_hsl(sr, sg, sb)
      from_hsl(hd, sd, ls)
    }
    _ => (dr, dg, db)
  }
}

///|
fn mix_nonseparable(
  dr : Double,
  dg : Double,
  db : Double,
  sr : Double,
  sg : Double,
  sb : Double,
  ad : Double,
  as_ : Double,
  ao : Double,
  key : String,
) -> (Double, Double, Double) {
  let (br, bg, bb) = nonseparable_beauty(key, dr, dg, db, sr, sg, sb)
  let cr = (as_ * ((1.0 - ad) * sr + ad * br) + (1.0 - as_) * ad * dr) / ao
  let cg = (as_ * ((1.0 - ad) * sg + ad * bg) + (1.0 - as_) * ad * dg) / ao
  let cb = (as_ * ((1.0 - ad) * sb + ad * bb) + (1.0 - as_) * ad * db) / ao
  (cr, cg, cb)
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
  let (cr, cg, cb) = if is_nonseparable(key) {
    mix_nonseparable(dr, dg, db, sr, sg, sb, ad, sa, ao, key)
  } else {
    (
      mix(dr, sr, ad, sa, ao, key),
      mix(dg, sg, ad, sa, ao, key),
      mix(db, sb, ad, sa, ao, key),
    )
  }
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
///
/// Group headers are records that carry a section marker and no channels. A
/// group's children are the following records with a strictly greater depth.
/// Children are composited recursively: for a group whose blend key is `pass`
/// they composite straight onto the parent canvas; otherwise they are
/// composited into a transparent sub-canvas and that sub-canvas is blended
/// onto the parent with the group's blend key and opacity.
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
  let warned_keys : Array[String] = []
  ignore(
    composite_range(
      layers,
      0,
      layers.length(),
      header,
      palette,
      opts,
      canvas,
      width,
      height,
      base_mask,
      false,
      warnings,
      warned_keys,
    ),
  )
  canvas
}

///|
/// Blend a group's freshly composited sub-canvas onto the parent.
fn composite_image_onto(
  dst : Rgba8Image,
  src : Rgba8Image,
  opacity : Int32,
  key : String,
) -> Unit {
  if src.width <= 0 || src.height <= 0 {
    return
  }
  for y in 0..<src.height {
    if y < 0 || y >= dst.height {
      continue
    }
    for x in 0..<src.width {
      if x < 0 || x >= dst.width {
        continue
      }
      let d_pixel = dst.get(x, y)
      let s_pixel = src.get(x, y)
      dst.set(x, y, composite_pixel(d_pixel, s_pixel, opacity, key, 1.0))
    }
  }
}

///|
/// Resolve a blend key, warning once per unsupported key.
fn resolve_blend_key(
  key : String,
  warnings : Array[String],
  warned_keys : Array[String],
) -> String {
  if blend_key_supported(key) {
    key
  } else {
    if !warned_keys.contains(key) {
      warned_keys.push(key)
      warnings.push("unsupported blend key '{key}' -> norm")
    }
    "norm"
  }
}

///|
/// Composite `layers[start..end)` onto `canvas`. Returns the updated
/// `has_base` flag. Group headers recurse on their children.
fn composite_range(
  layers : Array[Layer],
  start : Int32,
  end : Int32,
  header : Header,
  palette : Array[RGB8],
  opts : CompositeOptions,
  canvas : Rgba8Image,
  width : Int32,
  height : Int32,
  base_mask : Array[Int32],
  has_base_in : Bool,
  warnings : Array[String],
  warned_keys : Array[String],
) -> Bool raise PsdError {
  let mut has_base = has_base_in
  let mut i = start
  while i < end {
    let layer = layers[i]
    let is_group = layer.channels.length() == 0 && layer.section != 0
    if is_group {
      let group_depth = layer.depth
      let mut j = i + 1
      while j < end && layers[j].depth > group_depth {
        j = j + 1
      }
      let key = resolve_blend_key(layer.blend_key, warnings, warned_keys)
      if key == "pass" {
        has_base = composite_range(
          layers,
          i + 1,
          j,
          header,
          palette,
          opts,
          canvas,
          width,
          height,
          base_mask,
          has_base,
          warnings,
          warned_keys,
        )
      } else {
        let sub = Rgba8Image::new(width, height, 0x00000000)
        let sub_mask : Array[Int32] = Array::make(width * height, 255)
        ignore(
          composite_range(
            layers,
            i + 1,
            j,
            header,
            palette,
            opts,
            sub,
            width,
            height,
            sub_mask,
            false,
            warnings,
            warned_keys,
          ),
        )
        composite_image_onto(canvas, sub, layer.opacity, key)
      }
      i = j
    } else if layer.channels.length() > 0 {
      if opts.respect_visibility && !layer.visible {
        i = i + 1
        continue
      }
      if opts.only_layer_ids.length() > 0 &&
        !opts.only_layer_ids.contains(layer.id) {
        i = i + 1
        continue
      }
      let effective_key = resolve_blend_key(
        layer.blend_key,
        warnings,
        warned_keys,
      )
      let raster = raster_layer_with_mask(layer, header, palette, warnings)
      let img = raster.image
      if img.width <= 0 || img.height <= 0 {
        i = i + 1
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
            composite_pixel(
              dst,
              src,
              layer.opacity,
              effective_key,
              alpha_factor,
            ),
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
      i = i + 1
    } else {
      i = i + 1
    }
  }
  has_base
}
