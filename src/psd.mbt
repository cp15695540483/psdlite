///|
/// Top-level PSD/PSB document.
pub struct PsdFile {
  priv header : Header
  priv color_mode_data : ColorModeData
  priv resources : ImageResources
  priv layer_list : Array[Layer]
  priv warn : Array[String]
  priv merged_alpha : Bool
}

///|
/// Parse a whole document from memory. The Image Data Section is skipped.
pub fn PsdFile::from_bytes(bytes : Bytes) -> PsdFile raise PsdError {
  let r = ByteReader::new(bytes)
  let header = parse_header(r)
  let color_mode_data = parse_color_mode_data(r, header.color_mode)
  let resources = parse_resources(r)
  let layer_info = parse_layer_and_mask(r, header.version)
  let warn : Array[String] = []
  for w in resources.warnings {
    warn.push(w)
  }
  for w in layer_info.warnings {
    warn.push(w)
  }
  {
    header,
    color_mode_data,
    layer_list: layer_info.layers,
    resources,
    warn,
    merged_alpha: layer_info.has_merged_alpha,
  }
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
  composite_layers(
    self.layer_list,
    self.header,
    self.color_mode_data.palette,
    opts,
    self.warn,
  )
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
