///|
test "indexed palette is stored as three planes" {
  let psd = PsdFile::from_file("testdata/indexed8.psd")
  let palette = psd.color_mode_data.palette
  assert_eq(palette.length(), 256)
  assert_eq((palette[0].r, palette[0].g, palette[0].b), (0, 255, 0))
  assert_eq((palette[1].r, palette[1].g, palette[1].b), (1, 254, 3))
  assert_eq((palette[255].r, palette[255].g, palette[255].b), (255, 0, 253))
}

///|
test "short indexed palette is padded and warned" {
  let bytes = Bytes::from_array([
    b'\x00', b'\x00', b'\x00', b'\x03', b'\x0A', b'\x14', b'\x1E',
  ])
  let warnings : Array[String] = []
  let data = parse_color_mode_data_with_warnings(
    ByteReader::new(bytes),
    2,
    warnings,
  )
  assert_eq(data.palette.length(), 256)
  assert_eq(
    (data.palette[0].r, data.palette[0].g, data.palette[0].b),
    (10, 0, 0),
  )
  assert_eq(
    (data.palette[1].r, data.palette[1].g, data.palette[1].b),
    (20, 0, 0),
  )
  assert_eq(warnings.length(), 1)
}

///|
test "composite_fast prefers the stored merged image" {
  let header : Header = {
    version: 1,
    channels: 3,
    width: 2,
    height: 1,
    depth: 8,
    color_mode: 3,
    color_mode_name: "RGB",
  }
  let merged = Rgba8Image::new(2, 1, 0)
  merged.set(0, 0, rgba(1, 2, 3, 255))
  merged.set(1, 0, rgba(4, 5, 6, 255))
  let psd : PsdFile = {
    header,
    color_mode_data: { raw: Bytes::make(0, b'\x00'), palette: [], },
    resources: {
      count: 0,
      resolution: 0.0,
      resolution_unit: 0,
      icc_profile: Bytes::make(0, b'\x00'),
      alpha_names: [],
      warnings: [],
    },
    layer_list: [],
    warn: [],
    merged_alpha: false,
    merged_rgba: Some(merged),
  }
  let fast = psd.composite_fast()
  assert_eq(fast.width, 2)
  assert_eq(fast.get(0, 0), rgba(1, 2, 3, 255))
  assert_eq(fast.get(1, 0), rgba(4, 5, 6, 255))
  // Headers without an alpha channel get an opaque black backdrop; the
  // layerless document therefore differs from the stored merged pixels.
  let layered = psd.composite(CompositeOptions::default())
  assert_eq(layered.get(0, 0), 0x000000FF)
}
