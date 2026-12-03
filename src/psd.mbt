///|
/// Top-level PSD/PSB document.
pub struct PsdFile {
  priv header : Header
  priv color_mode_data : ColorModeData
  priv resources : ImageResources
  priv layer_list : Array[Layer]
  priv warn : Array[String]
  priv merged_alpha : Bool
  priv merged_rgba : Rgba8Image?
}

///|
/// Parse a whole document from memory, including the merged Image Data Section.
pub fn PsdFile::from_bytes(bytes : Bytes) -> PsdFile raise PsdError {
  let r = ByteReader::new(bytes)
  let header = parse_header(r)
  let warn : Array[String] = []
  let color_mode_data = parse_color_mode_data_with_warnings(
    r,
    header.color_mode,
    warn,
  )
  let resources = parse_resources(r)
  let layer_info = parse_layer_and_mask(r, header.version)
  for w in resources.warnings {
    warn.push(w)
  }
  for w in layer_info.warnings {
    warn.push(w)
  }
  let merged_rgba = if r.remaining() >= 2 {
    let supported = try {
      header.check_pixels()
      true
    } catch {
      _ => false
    }
    if supported {
      Some(parse_merged_image(r, header, color_mode_data.palette))
    } else {
      None
    }
  } else {
    None
  }
  {
    header,
    color_mode_data,
    layer_list: layer_info.layers,
    resources,
    warn,
    merged_alpha: layer_info.has_merged_alpha,
    merged_rgba,
  }
}

///|
/// Decode the merged image planes. The section starts with the compression
/// word; ZIP data covers all channel planes as one stream, so prediction is
/// undone over `height * channels` rows of `width` samples.
fn decode_merged_samples(
  r : ByteReader,
  header : Header,
) -> Array[Byte] raise PsdError {
  let compression = r.read_u16()
  let plane = header.width * header.height
  let rows = header.height * header.channels
  let total = plane * header.channels
  let sample_width = header.depth / 8
  let total_bytes = total * sample_width
  if plane < 0 || total < 0 {
    raise InvalidValue("merged size", total)
  }
  let out : Array[Byte] = []
  if compression == 0 {
    append_samples(r.read_bytes(total_bytes), sample_width, out)
  } else if compression == 1 {
    let counts : Array[Int32] = []
    let mut sum = 0
    for _ in 0..<rows {
      let c = if header.version == 2 { r.read_u32() } else { r.read_u16() }
      counts.push(c)
      sum = sum + c
    }
    if sum > r.remaining() {
      raise InvalidValue("merged rle counts", r.pos)
    }
    for row in 0..<rows {
      let start = r.pos
      let encoded = r.peek(start, start + counts[row])
      let decoded = decode_rle_row(encoded, header.width * sample_width, row)
      append_samples(Bytes::from_array(decoded), sample_width, out)
      r.skip(counts[row])
    }
  } else if compression == 2 || compression == 3 {
    let compressed = r.read_bytes(r.remaining())
    let raw = inflate_zlib(compressed, total_bytes)
    if raw.length() != total_bytes {
      raise InvalidValue("merged image length", raw.length())
    }
    if compression == 2 {
      append_samples(raw, sample_width, out)
    } else if sample_width == 2 {
      append_samples(
        Bytes::from_array(undo_prediction_16(raw, header.width, rows)),
        2,
        out,
      )
    } else {
      append_samples(
        Bytes::from_array(undo_prediction(raw, header.width, rows)),
        1,
        out,
      )
    }
  } else {
    raise InvalidValue("compression", compression)
  }
  if out.length() != total {
    raise InvalidValue("merged image length", out.length())
  }
  out
}

///|
fn merged_image_from(
  samples : Array[Byte],
  header : Header,
  palette : Array[RGB8],
) -> Rgba8Image {
  let width = header.width
  let height = header.height
  let plane = width * height
  let image = Rgba8Image::new(width, height, 0x000000FF)
  let alpha_plane = if header.color_mode == 1 {
    if header.channels >= 2 {
      1
    } else {
      -1
    }
  } else if header.color_mode == 2 {
    if header.channels >= 2 {
      1
    } else {
      -1
    }
  } else if header.color_mode == 4 {
    if header.channels >= 5 {
      4
    } else {
      -1
    }
  } else if header.channels >= 4 {
    3
  } else {
    -1
  }
  for y in 0..<height {
    for x in 0..<width {
      let i = y * width + x
      let mut r = 0
      let mut g = 0
      let mut b = 0
      if header.color_mode == 3 {
        r = samples[i].to_int()
        g = samples[plane + i].to_int()
        b = samples[2 * plane + i].to_int()
      } else if header.color_mode == 1 {
        let v = samples[i].to_int()
        r = v
        g = v
        b = v
      } else if header.color_mode == 4 {
        // Stored inverted: 0 is full ink.
        let c = 255 - samples[i].to_int()
        let m = 255 - samples[plane + i].to_int()
        let y = 255 - samples[2 * plane + i].to_int()
        let k = 255 - samples[3 * plane + i].to_int()
        r = 255 - min_int(c + k, 255)
        g = 255 - min_int(m + k, 255)
        b = 255 - min_int(y + k, 255)
      } else {
        let idx = samples[i].to_int()
        if idx < palette.length() {
          r = palette[idx].r
          g = palette[idx].g
          b = palette[idx].b
        }
      }
      let a = if alpha_plane >= 0 {
        samples[alpha_plane * plane + i].to_int()
      } else {
        255
      }
      image.set(x, y, rgba(r, g, b, a))
    }
  }
  image
}

///|
fn parse_merged_image(
  r : ByteReader,
  header : Header,
  palette : Array[RGB8],
) -> Rgba8Image raise PsdError {
  header.check_pixels()
  merged_image_from(decode_merged_samples(r, header), header, palette)
}

///|
/// Read a file through `moonbitlang/x/fs` (see docs/format-notes.md R3).
pub fn PsdFile::from_file(path : String) -> PsdFile raise PsdError {
  let data = @fs.read_file_to_bytes(path) catch {
    IOError(msg) => raise InvalidValue("cannot read \{path}: \{msg}", 0)
  }
  PsdFile::from_bytes(data)
}

///|
pub fn PsdFile::header(self : PsdFile) -> Header {
  self.header
}

///|
pub fn PsdFile::layers(self : PsdFile) -> Array[Layer] {
  self.layer_list
}

///|
pub fn PsdFile::warnings(self : PsdFile) -> Array[String] {
  self.warn
}

///|
pub fn PsdFile::has_merged_alpha(self : PsdFile) -> Bool {
  self.merged_alpha
}

///|
pub fn PsdFile::resolution_text(self : PsdFile) -> String {
  self.resources.resolution_text()
}

///|
pub fn PsdFile::icc_bytes(self : PsdFile) -> Int32 {
  self.resources.icc_profile.length()
}

///|
pub fn PsdFile::resource_count(self : PsdFile) -> Int32 {
  self.resources.count
}

///|
pub fn PsdFile::alpha_names(self : PsdFile) -> Array[String] {
  self.resources.alpha_names
}

///|
fn PsdFile::has_enabled_mask(self : PsdFile) -> Bool {
  for layer in self.layer_list {
    match layer.mask() {
      Some(mask) => if mask.enabled() { return true }
      None => ()
    }
  }
  false
}

///|
fn PsdFile::default_background(self : PsdFile) -> UInt32 {
  if self.has_enabled_mask() {
    // A pixel mask can expose the backdrop even when the file header has no
    // alpha channel. Match psd-tools' default transparent-white backdrop.
    return 0xFFFFFF00
  }
  let has_alpha = if self.header.color_mode == 1 || self.header.color_mode == 2 {
    self.header.channels >= 2
  } else if self.header.color_mode == 4 {
    self.header.channels >= 5
  } else {
    self.header.channels >= 4
  }
  if has_alpha {
    0x00000000
  } else {
    0x000000FF
  }
}

///|
pub fn PsdFile::composite(
  self : PsdFile,
  opts : CompositeOptions,
) -> Rgba8Image raise PsdError {
  if self.merged_alpha {
    // The first alpha channel carries the merged transparency when the layer
    // count is stored as a negative number. v1 keeps the per-layer alpha and
    // only records the divergence instead of silently producing other pixels.
    self.warn.push("merged alpha channel present; per-layer alpha used")
  }
  let effective = if opts.background_set {
    opts
  } else {
    {
      background: self.default_background(),
      background_set: true,
      respect_visibility: opts.respect_visibility,
      respect_clipping: opts.respect_clipping,
      only_layer_ids: opts.only_layer_ids,
    }
  }
  composite_layers(
    self.layer_list,
    self.header,
    self.color_mode_data.palette,
    effective,
    self.warn,
  )
}

///|
/// The merged image Photoshop stored, when the section is present and the
/// document is 8-bit RGB/Grayscale/Indexed.
pub fn PsdFile::merged_image(self : PsdFile) -> Rgba8Image? {
  self.merged_rgba
}

///|
pub fn PsdFile::has_merged_image(self : PsdFile) -> Bool {
  match self.merged_rgba {
    Some(_) => true
    None => false
  }
}

///|
/// Return the stored merged image when available, otherwise composite layers.
/// Composite options do not apply to the stored image.
pub fn PsdFile::composite_fast(self : PsdFile) -> Rgba8Image raise PsdError {
  match self.merged_rgba {
    Some(image) => image
    None => self.composite(CompositeOptions::default())
  }
}

///|
/// Decode the layer's pixel mask (channel id -2) as an opaque grayscale image,
/// sized by the mask rectangle. Returns `None` when the layer has no mask.
pub fn PsdFile::mask_image(
  self : PsdFile,
  index : Int32,
) -> Rgba8Image? raise PsdError {
  if index < 0 || index >= self.layer_list.length() {
    raise InvalidValue("layer index", index)
  }
  let layer = self.layer_list[index]
  let mask = match layer.mask() {
    Some(m) => m
    None => return None
  }
  let width = mask.rect().width()
  let height = mask.rect().height()
  if width <= 0 || height <= 0 {
    return None
  }
  self.header.check_pixels()
  for i in 0..<layer.channels.length() {
    if layer.channels[i].id == -2 {
      let data = decode_channel_depth(
        layer.channel_data[i],
        width,
        height,
        self.header.version,
        self.header.depth / 8,
      )
      let image = Rgba8Image::new(width, height, 0x000000FF)
      for y in 0..<height {
        for x in 0..<width {
          let v = data.samples[y * width + x].to_int()
          image.set(x, y, rgba(v, v, v, 255))
        }
      }
      return Some(image)
    }
  }
  None
}

///|
pub fn PsdFile::layer_image(
  self : PsdFile,
  index : Int32,
) -> Rgba8Image raise PsdError {
  if index < 0 || index >= self.layer_list.length() {
    raise InvalidValue("layer index", index)
  }
  raster_layer(
    self.layer_list[index],
    self.header,
    self.color_mode_data.palette,
    self.warn,
  )
}
