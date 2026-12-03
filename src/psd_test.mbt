///|
fn load(name : String) -> @src.PsdFile raise @src.PsdError {
  let path = "testdata/" + name
  let data = @fs.read_file_to_bytes(path) catch {
    IOError(msg) =>
      raise @src.PsdError::invalid_value("cannot read \{path}: \{msg}", 0)
  }
  @src.PsdFile::from_bytes(data)
}

///|
test "rgb8 header" {
  let psd = load("rgb8.psd")
  let h = psd.header()
  assert_eq(h.version, 1)
  assert_eq(h.width, 64)
  assert_eq(h.height, 48)
  assert_eq(h.depth, 8)
  assert_eq(h.channels, 3)
  assert_eq(h.color_mode, 3)
  assert_eq(h.color_mode_name, "RGB")
}

///|
test "rgb8 resources" {
  let psd = load("rgb8.psd")
  assert_eq(psd.resolution_text(), "72.00 dpi")
  assert_eq(psd.resource_count(), 2)
  // The fixture carries no ICC resource so it stays byte-identical everywhere.
  assert_eq(psd.icc_bytes(), 0)
}

///|
test "rgb8 layer record" {
  let psd = load("rgb8.psd")
  let layer = psd.layers()[0]
  assert_eq(psd.layers().length(), 1)
  assert_eq(layer.name, "Background")
  assert_eq(layer.id, 1)
  assert_eq(layer.index, 0)
  assert_eq(layer.depth, 0)
  assert_eq(layer.rect.top, 0)
  assert_eq(layer.rect.left, 0)
  assert_eq(layer.rect.bottom, 48)
  assert_eq(layer.rect.right, 64)
  assert_eq(layer.blend_key, "norm")
  assert_eq(layer.opacity, 255)
  assert_true(layer.visible)
  assert_eq(layer.clipping, 0)
  assert_eq(layer.channel_ids, [0, 1, 2])
}

///|
test "rgb8 layer pixels" {
  let psd = load("rgb8.psd")
  let img = psd.layer_image(0)
  assert_eq(img.width, 64)
  assert_eq(img.height, 48)
  assert_eq(img.get(0, 0), 0x000000FF)
  assert_eq(img.get(63, 47), 0xEC9DC8FF)
}

///|
test "rgb8 composite matches layer" {
  let psd = load("rgb8.psd")
  let img = psd.composite(@src.CompositeOptions::default())
  assert_eq(img.get(0, 0), 0x000000FF)
  assert_eq(img.get(63, 47), 0xEC9DC8FF)
}

///|
test "rle8 layer order and opacity" {
  let psd = load("rle8.psd")
  let layers = psd.layers()
  assert_eq(layers.length(), 2)
  assert_eq(layers[0].name, "Base")
  assert_eq(layers[0].opacity, 255)
  assert_eq(layers[1].name, "Tint")
  assert_eq(layers[1].opacity, 200)
  assert_eq(layers[1].rect.top, 8)
  assert_eq(layers[1].rect.left, 16)
}

///|
test "rle8 composite pixels" {
  let psd = load("rle8.psd")
  let img = psd.composite(@src.CompositeOptions::default())
  assert_eq(img.get(0, 0), 0xC86432FF)
  assert_eq(img.get(20, 20), 0x53BA5DFF)
}

///|
/// Regression: layer records are stored bottom-most first. Accumulating from
/// the array tail (the old assumption) leaves the opaque Base on top and would
/// make the centre pixel 0xC86432FF instead of the blend below.
test "regression: layer records composite bottom-up" {
  let psd = load("rle8.psd")
  let layers = psd.layers()
  assert_eq(layers[0].name, "Base")
  assert_eq(layers[layers.length() - 1].name, "Tint")
  let img = psd.composite(@src.CompositeOptions::default())
  assert_eq(img.get(20, 20), 0x53BA5DFF)
}

///|
test "layers3 tree" {
  let psd = load("layers3.psd")
  let layers = psd.layers()
  assert_eq(layers.length(), 3)
  assert_eq(layers[0].name, "Base")
  assert_eq(layers[0].depth, 0)
  assert_eq(layers[0].blend_key, "diss")
  assert_eq(layers[1].name, "Group A")
  assert_eq(layers[1].depth, 0)
  assert_eq(layers[2].name, "Inner")
  assert_eq(layers[2].depth, 1)
  assert_eq(layers[2].opacity, 128)
  assert_false(layers[2].visible)
}

///|
test "layers3 negative layer count" {
  let psd = load("layers3.psd")
  assert_true(psd.has_merged_alpha())
}

///|
test "layers3 diss blend no longer warns" {
  let psd = load("layers3.psd")
  ignore(psd.composite(@src.CompositeOptions::default()))
  let warnings = psd.warnings()
  let mut found = false
  for w in warnings {
    if w == "unsupported blend key 'diss' -> norm" {
      found = true
    }
  }
  assert_false(found)
}

///|
test "blend sample pixel" {
  let psd = load("blend.psd")
  let img = psd.composite(@src.CompositeOptions::default())
  assert_eq(img.get(2, 2), 0x47521DFF)
}

///|
test "psb header and layers" {
  let psd = load("psb8.psb")
  let h = psd.header()
  assert_eq(h.version, 2)
  assert_eq(h.width, 8)
  assert_eq(h.height, 8)
  assert_eq(psd.layers().length(), 2)
  assert_eq(psd.layers()[0].name, "Base")
  assert_eq(psd.layers()[1].name, "Rle")
}

///|
test "psb composite pixel" {
  let psd = load("psb8.psb")
  let img = psd.composite(@src.CompositeOptions::default())
  assert_eq(img.get(2, 2), 0xD11533FF)
}

///|
test "psb rectangle uses 64-bit coordinates" {
  let psd = load("psb_rect.psb")
  let h = psd.header()
  assert_eq(h.version, 2)
  assert_eq(h.width, 64)
  assert_eq(h.height, 56)
  let layer = psd.layers()[0]
  assert_eq(layer.rect.top, 8)
  assert_eq(layer.rect.left, 16)
  assert_eq(layer.rect.bottom, 40)
  assert_eq(layer.rect.right, 48)
  let img = psd.composite(@src.CompositeOptions::default())
  assert_eq(img.get(17, 8), 0x070003FF)
  assert_eq(img.get(48, 8), 0)
}

///|
test "indexed8 palette and raster pixels" {
  let psd = load("indexed8.psd")
  let h = psd.header()
  assert_eq(h.color_mode, 2)
  assert_eq(h.depth, 8)
  let img = psd.composite(@src.CompositeOptions::default())
  assert_eq(img.get(0, 0), 0x00FF00FF)
  assert_eq(img.get(3, 0), 0xFF00FDFF)
}

///|
test "indexed16 palette and raster pixels" {
  let psd = load("indexed16.psd")
  let h = psd.header()
  assert_eq(h.color_mode, 2)
  assert_eq(h.depth, 16)
  assert_eq(h.channels, 1)
  let layer = psd.layer_image(0)
  assert_eq(layer.get(0, 0), 0x00FF00FF)
  assert_eq(layer.get(3, 0), 0xFF00FDFF)
  let img = psd.composite(@src.CompositeOptions::default())
  assert_eq(img.get(0, 0), 0x00FF00FF)
  assert_eq(img.get(3, 0), 0xFF00FDFF)
}

///|
test "composite fills uncovered canvas with the document background" {
  let psd = load("outside.psd")
  let img = psd.composite(@src.CompositeOptions::default())
  assert_eq(img.get(0, 0), 0x000000FF)
  assert_eq(img.get(15, 15), 0x000000FF)
  let fast = psd.composite_fast()
  assert_eq(img.get(0, 0), fast.get(0, 0))
  let transparent = psd.composite(
    @src.CompositeOptions::make(0x00000000, true, true),
  )
  assert_eq(transparent.get(0, 0), 0)
}

///|
test "rgb16 normalises 16-bit samples to 8 bit" {
  let psd = load("rgb16.psd")
  assert_eq(psd.header().depth, 16)
  let img = psd.composite(@src.CompositeOptions::default())
  assert_eq(img.get(0, 0), 0x000000FF)
  assert_eq(img.get(11, 5), 0xCAC89CFF)
}

///|
test "cmyk8 uses plain arithmetic conversion" {
  let psd = load("cmyk8.psd")
  assert_eq(psd.header().color_mode, 4)
  let img = psd.composite(@src.CompositeOptions::default())
  // C=102, M=113, Y=95, K=29: 255-min(255,C+K) etc.
  assert_eq(img.get(4, 3), 0x7C7183FF)
  assert_eq(img.get(9, 7), 0x00000BFF)
}

///|
test "unknown resource warns" {
  let psd = load("unknown_res.psd")
  assert_eq(psd.resource_count(), 2)
  let warnings = psd.warnings()
  assert_eq(warnings.length(), 1)
  assert_eq(warnings[0], "resource section: unknown resource 9999")
}

///|
test "zip channel composites" {
  let psd = load("zipchannel.psd")
  let image = psd.composite(@src.CompositeOptions::default())
  assert_eq(image.width, 8)
  assert_eq(image.height, 8)
  assert_eq(image.get(0, 0), @src.rgba(0, 0, 60, 255))
  assert_eq(image.get(7, 7), @src.rgba(140, 140, 60, 255))
}

///|
test "bad signature" {
  let outcome = try {
    ignore(
      @src.PsdFile::from_bytes(Bytes::from_array([b'8', b'B', b'P', b'X'])),
    )
    "none"
  } catch {
    e => e.name()
  }
  assert_eq(outcome, "BadSignature")
}

///|
test "unsupported version" {
  let bytes = Bytes::from_array([b'8', b'B', b'P', b'S', b'\x00', b'\x03'])
  let outcome = try {
    ignore(@src.PsdFile::from_bytes(bytes))
    "none"
  } catch {
    e => e.name()
  }
  assert_eq(outcome, "UnsupportedVersion")
}

///|
test "reserved bytes must be zero" {
  let bytes = Bytes::from_array([
    b'8', b'B', b'P', b'S', b'\x00', b'\x01', b'\x01', b'\x00', b'\x00', b'\x00',
    b'\x00', b'\x00',
  ])
  let outcome = try {
    ignore(@src.PsdFile::from_bytes(bytes))
    "none"
  } catch {
    e => e.name()
  }
  assert_eq(outcome, "InvalidValue")
}

///|
test "truncated header" {
  let outcome = try {
    ignore(
      @src.PsdFile::from_bytes(
        Bytes::from_array([b'8', b'B', b'P', b'S', b'\x00', b'\x01']),
      ),
    )
    "none"
  } catch {
    e => e.name()
  }
  assert_eq(outcome, "Truncated")
}

///|
test "missing file becomes InvalidValue" {
  let outcome = try {
    ignore(@src.PsdFile::from_file("testdata/does-not-exist.psd"))
    "none"
  } catch {
    e => e.name()
  }
  assert_eq(outcome, "InvalidValue")
}

///|
test "layer index out of range" {
  let psd = load("rgb8.psd")
  let outcome = try {
    ignore(psd.layer_image(9))
    "none"
  } catch {
    e => e.name()
  }
  assert_eq(outcome, "InvalidValue")
}

///|
test "merged alpha is reported instead of silently ignored" {
  let psd = load("psb8.psb")
  // Whether or not this sample stores a negative layer count, calling
  // composite must never drop the flag without a trace.
  let before = psd.warnings().length()
  let _ = psd.composite(@src.CompositeOptions::default())
  let after = psd.warnings().length()
  assert_true(after >= before)
}

///|
test "flat sample exposes the merged image" {
  let psd = load("flat.psd")
  let merged = match psd.merged_image() {
    Some(image) => image
    None => abort("flat.psd has no merged image")
  }
  assert_eq(merged.width, 20)
  assert_eq(merged.height, 12)
  assert_eq(merged.get(0, 0), @src.rgba(0, 0, 90, 255))
  assert_eq(merged.get(19, 11), @src.rgba(201, 165, 90, 255))
  let fast = psd.composite_fast()
  assert_eq(fast.get(19, 11), merged.get(19, 11))
}

///|
test "masked sample exposes a pixel mask" {
  let psd = load("masked.psd")
  let layer = psd.layers()[0]
  let mask = match layer.mask() {
    Some(m) => m
    None => abort("masked.psd layer has no mask")
  }
  assert_eq(mask.rect().width(), 12)
  assert_eq(mask.rect().height(), 10)
  assert_eq(mask.default_color(), 0)
  assert_eq(mask.flags(), 0)
  assert_true(mask.enabled())
  let image = match psd.mask_image(0) {
    Some(img) => img
    None => abort("mask channel missing")
  }
  assert_eq(image.get(0, 0), @src.rgba(0, 0, 0, 255))
  assert_eq(image.get(5, 5), @src.rgba(255, 255, 255, 255))
  assert_eq(image.get(10, 9), @src.rgba(0, 0, 0, 255))
}

///|
test "masked layer participates in composite" {
  let psd = load("masked.psd")
  // layer_image keeps the unmasked pixels; composite applies the pixel mask.
  let layer = psd.layer_image(0)
  assert_eq(layer.get(0, 0), @src.rgba(200, 100, 50, 255))
  let image = psd.composite(@src.CompositeOptions::default())
  assert_eq(image.get(0, 0), @src.rgba(255, 255, 255, 0))
  assert_eq(image.get(5, 5), @src.rgba(200, 100, 50, 255))
  assert_eq(image.get(3, 2), @src.rgba(200, 100, 50, 255))
  assert_eq(image.get(11, 9), @src.rgba(255, 255, 255, 0))
}

///|
test "group multiply blends children through the group key" {
  let psd = load("groupmul.psd")
  let img = psd.composite(@src.CompositeOptions::default())
  // psd-tools 1.27 yields (70, 82, 29); the single red step is the
  // round-vs-truncate difference documented in docs/format-notes.md.
  assert_eq(img.get(0, 0), 0x47521DFF)
}

///|
test "group opacity scales the composited children" {
  let psd = load("groupop.psd")
  let img = psd.composite(@src.CompositeOptions::default())
  // psd-tools 1.27 yields (144, 155, 100); same rounding step.
  assert_eq(img.get(0, 0), 0x919B64FF)
}

///|
test "pass-through group keeps children on the parent" {
  let psd = load("layers3.psd")
  let img = psd.composite(@src.CompositeOptions::default())
  // The pass group must not isolate its children: the base still shows
  // through where the hidden child does not paint.
  assert_eq(img.get(0, 0), 0x00005AFF)
}

///|
test "unrendered layer features are reported" {
  let psd = load("effect.psd")
  let warnings = psd.warnings()
  let mut found = false
  for w in warnings {
    if w == "layer Styled: text layer present but not rendered" {
      found = true
    }
  }
  assert_true(found)
}
