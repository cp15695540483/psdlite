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
  // Layer compositing would return the empty backdrop, so the stored image
  // must be the one that was returned above.
  let layered = psd.composite(CompositeOptions::default())
  assert_eq(layered.get(0, 0), 0)
}
