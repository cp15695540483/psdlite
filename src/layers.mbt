///|
/// Rectangle in PSD layer space; `top`/`left` may be negative.
pub struct Rect {
  top : Int32
  left : Int32
  bottom : Int32
  right : Int32
}

///|
pub fn Rect::width(self : Rect) -> Int32 {
  self.right - self.left
}

///|
pub fn Rect::height(self : Rect) -> Int32 {
  self.bottom - self.top
}

///|
/// One channel descriptor inside a layer record.
pub struct ChannelInfo {
  id : Int32
  length : Int32
}

///|
/// Pixel mask descriptor attached to a layer. The samples live in the layer
/// channel with id -2; see `PsdFile::mask_image`.
pub struct LayerMask {
  rect : Rect
  default_color : Int32
  flags : Int32
}

///|
pub fn LayerMask::rect(self : LayerMask) -> Rect {
  self.rect
}

///|
pub fn LayerMask::default_color(self : LayerMask) -> Int32 {
  self.default_color
}

///|
/// Mask flags: bit0 position relative to layer, bit1 disabled, bit2 inverted,
/// bit3 user mask rendered from other data, bit4 parameters applied.
pub fn LayerMask::flags(self : LayerMask) -> Int32 {
  self.flags
}

///|
pub fn LayerMask::enabled(self : LayerMask) -> Bool {
  (self.flags & 0x02) == 0
}

///|
/// A layer as exposed by the public API.
pub struct Layer {
  mut index : Int32
  mut depth : Int32
  name : String
  id : Int32
  rect : Rect
  blend_key : String
  opacity : Int32
  visible : Bool
  clipping : Int32
  channel_ids : Array[Int32]
  priv channels : Array[ChannelInfo]
  priv mut channel_data : Array[Bytes]
  priv section : Int32
  priv mask : LayerMask?
}

///|
/// Result of the Layer and Mask Information Section.
pub struct LayerInfo {
  layers : Array[Layer]
  has_merged_alpha : Bool
  warnings : Array[String]
}

///|
const SECTION_OTHER : Int32 = 0

///|
const SECTION_OPEN : Int32 = 1

///|
const SECTION_CLOSED : Int32 = 2

///|
const SECTION_BOUNDING : Int32 = 3

///|
fn read_length(r : ByteReader, version : Int32) -> Int32 raise PsdError {
  if version == 1 {
    r.read_u32()
  } else {
    r.read_u64().to_int()
  }
}

///|
fn looks_like_block_tag(r : ByteReader, offset : Int32) -> Bool raise PsdError {
  if offset < r.pos || offset + 4 > r.limit {
    return false
  }
  let tag = r.peek(offset, offset + 4)
  let text = ByteReader::new(tag).read_string4()
  text == "8BIM" || text == "8B64"
}

///|
/// R2 (docs/format-notes.md): an `8B64` block does **not** always use an
/// 8-byte length. Peek the 4-byte candidate: if its block ends exactly on the
/// extra-data boundary or on the next block signature, it is a 4-byte length;
/// otherwise consume four more bytes and treat it as a 64-bit length.
fn read_block_length(
  r : ByteReader,
  signature : String,
  version : Int32,
  extra_end : Int32,
  force_qword : Bool,
) -> Int32 raise PsdError {
  if signature != "8B64" || version == 1 {
    return r.read_u32()
  }
  if force_qword {
    return r.read_u64().to_int()
  }
  let hi = r.read_u32()
  let end4 = r.pos + hi
  if hi <= extra_end - r.pos &&
    (end4 == extra_end || looks_like_block_tag(r, end4)) {
    hi
  } else {
    let lo = r.read_u32()
    ((hi.to_int64() << 32) | lo.to_int64()).to_int()
  }
}

///|
/// Read the mask block: rectangle, default colour and flags. Real-mask fields,
/// parameters and padding are skipped; only the -2 channel carries pixels.
fn parse_mask(r : ByteReader) -> LayerMask? raise PsdError {
  let length = r.read_u32()
  if length == 0 {
    return None
  }
  let end = r.pos + length
  if end > r.limit {
    raise InvalidValue("layer mask", r.pos)
  }
  let top = r.read_i32()
  let left = r.read_i32()
  let bottom = r.read_i32()
  let right = r.read_i32()
  let default_color = r.read_u8().reinterpret_as_int()
  let flags = r.read_u8().reinterpret_as_int()
  r.seek_to(end)
  Some({ rect: { top, left, bottom, right, }, default_color, flags, })
}

///|
/// PSD stores rectangle coordinates as 4-byte integers; PSB stores 8-byte
/// integers. Both are narrowed to Int32 for the public Rect type.
fn read_rect_coord(r : ByteReader, version : Int32) -> Int32 raise PsdError {
  if version == 2 {
    r.read_i64_to_i32()
  } else {
    r.read_i32()
  }
}

///|
/// Additional-layer-info keys whose rendering this build does not implement.
/// Detected so the caller is told, instead of silently dropping the effect.
fn unrendered_feature_name(key : String) -> String? {
  match key {
    "fxrp" | "lmfx" | "lrFX" | "lfx2" => Some("layer effects")
    "TySh" => Some("text layer")
    "SoLd" | "PlLd" | "SoLE" => Some("smart object")
    "brit"
    | "levl"
    | "curv"
    | "hue2"
    | "blnc"
    | "mixr"
    | "grdm"
    | "phfl"
    | "expA"
    | "vibA"
    | "nvrt"
    | "thrs"
    | "post"
    | "clrL" => Some("adjustment layer")
    "vmsk" | "vsms" => Some("vector mask")
    "iOpa" => Some("fill opacity")
    "artb" | "artd" => Some("artboard")
    _ => None
  }
}

///|
fn parse_layer_record(
  r : ByteReader,
  version : Int32,
  warnings : Array[String],
  force_b64_qword : Bool,
) -> Layer raise PsdError {
  let top = read_rect_coord(r, version)
  let left = read_rect_coord(r, version)
  let bottom = read_rect_coord(r, version)
  let right = read_rect_coord(r, version)
  let channel_count = r.read_u16()
  let channels : Array[ChannelInfo] = []
  let channel_ids : Array[Int32] = []
  for _ in 0..<channel_count {
    let id = r.read_i16()
    let length = read_length(r, version)
    channels.push({ id, length, })
    channel_ids.push(id)
  }
  let blend_signature = r.read_string4()
  if blend_signature != "8BIM" {
    raise BadSignature(blend_signature)
  }
  let blend_key = r.read_string4()
  let opacity = r.read_u8().reinterpret_as_int()
  let clipping = r.read_u8().reinterpret_as_int()
  let flags = r.read_u8().reinterpret_as_int()
  ignore(r.read_u8())
  let extra_length = r.read_u32()
  let extra_end = r.pos + extra_length
  if extra_end > r.limit {
    raise InvalidValue("layer extra", r.pos)
  }
  r.set_limit(extra_length)
  // Layer mask data
  let mask = parse_mask(r)
  // Layer blending ranges
  let range_length = r.read_u32()
  r.skip(range_length)
  // Pascal name, padded to 4
  let mut name = r.read_pascal_string_padded(4)
  let mut section : Int32 = SECTION_OTHER
  let mut id : Int32 = 0
  while r.pos + 12 <= extra_end {
    let block_start = r.pos
    let signature = r.read_string4()
    let key = r.read_string4()
    if signature != "8BIM" && signature != "8B64" {
      warnings.push("layer extra: unknown signature \{signature}")
      break
    }
    let length = read_block_length(
      r, signature, version, extra_end, force_b64_qword,
    )
    let block_end = r.pos + length
    if block_end > extra_end {
      warnings.push("layer extra: block \{key} overruns extra data")
      break
    }
    r.set_limit(length)
    if key == "luni" {
      let parsed = try {
        let count = r.read_u32()
        let text = r.read_bytes(2 * count)
        Some(
          @utf16.decode(
            text.clamped_view(start=0, end=text.length()),
            ignore_bom=true,
            endianness=@utf16.Big,
          ),
        )
      } catch {
        _ => None
      }
      match parsed {
        Some(t) => name = t
        None => warnings.push("layer extra: malformed luni")
      }
    } else if key == "lsct" {
      section = r.read_u32()
    } else if key == "lyid" {
      id = r.read_u32()
    } else {
      match unrendered_feature_name(key) {
        Some(what) =>
          warnings.push("layer \{name}: \{what} present but not rendered")
        None => ()
      }
    }
    r.restore_limit()
    r.seek_to(block_end)
    ignore(block_start)
  }
  r.restore_limit()
  r.seek_to(extra_end)
  {
    index: 0,
    depth: 0,
    name,
    id,
    rect: { top, left, bottom, right, },
    blend_key,
    opacity,
    visible: (flags & 0x02) == 0,
    clipping,
    channel_ids,
    channels,
    channel_data: [],
    section,
    mask,
  }
}

///|
pub fn Layer::mask(self : Layer) -> LayerMask? {
  self.mask
}

///|
fn group_opened_by_three(records : Array[Layer]) -> Bool {
  for layer in records {
    if layer.section == SECTION_BOUNDING {
      return true
    }
    if layer.section == SECTION_OPEN || layer.section == SECTION_CLOSED {
      return false
    }
  }
  true
}

///|
/// Read the Layer and Mask Information Section. Only the layer info block is
/// interpreted; the remaining sub sections are skipped in one step.
pub fn parse_layer_and_mask(
  r : ByteReader,
  version : Int32,
) -> LayerInfo raise PsdError {
  let warnings : Array[String] = []
  let section_length = read_length(r, version)
  if section_length == 0 {
    return { layers: [], has_merged_alpha: false, warnings, }
  }
  r.set_limit(section_length)
  let info_length = read_length(r, version)
  let mut has_merged_alpha = false
  let records : Array[Layer] = []
  if info_length > 0 {
    r.set_limit(info_length)
    let layer_count = r.read_i16()
    let count = if layer_count < 0 { -layer_count } else { layer_count }
    if layer_count < 0 {
      has_merged_alpha = true
    }
    for _ in 0..<count {
      records.push(parse_layer_record(r, version, warnings, false))
    }
    // Channel image data follows, in record / channel order.
    for layer in records {
      let data : Array[Bytes] = []
      for channel in layer.channels {
        let payload = r.read_bytes(channel.length)
        data.push(payload)
      }
      layer.channel_data = data
    }
    r.restore_limit()
  }
  // Global layer mask info + additional layer info are not interpreted.
  r.skip(r.remaining())
  r.restore_limit()
  // Flatten the layer tree. Two marker conventions are accepted:
  //   * real PSD/PSB files: `3` is the group header, `1`/`2` closes it;
  //   * the design manual's convention: `1`/`2` opens, `3` closes (F5).
  // The first section marker in record order decides which convention applies.
  let three_opens = group_opened_by_three(records)
  let layers : Array[Layer] = []
  let mut depth = 0
  for layer in records {
    let section = layer.section
    let opens = if three_opens {
      section == SECTION_BOUNDING
    } else {
      section == SECTION_OPEN || section == SECTION_CLOSED
    }
    let closes = if three_opens {
      section == SECTION_OPEN || section == SECTION_CLOSED
    } else {
      section == SECTION_BOUNDING
    }
    if opens {
      layer.depth = depth
      layers.push(layer)
      depth = depth + 1
    } else if closes {
      if depth > 0 {
        depth = depth - 1
      }
    } else {
      layer.depth = depth
      layers.push(layer)
    }
  }
  for i in 0..<layers.length() {
    layers[i].index = i
  }
  { layers, has_merged_alpha, warnings, }
}
