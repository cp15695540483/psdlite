///|
test "blend multiply single pixel" {
  let out = composite_pixel(
    rgba(200, 100, 50, 255),
    rgba(100, 200, 150, 128),
    255,
    "mul ",
    1.0,
  )
  assert_eq(out, 0x8B5928FF)
}

///|
test "blend screen single pixel" {
  let out = composite_pixel(
    rgba(200, 100, 50, 255),
    rgba(100, 200, 150, 128),
    255,
    "scrn",
    1.0,
  )
  assert_eq(out, 0xD3A16FFF)
}

///|
test "blend overlay single pixel" {
  let out = composite_pixel(
    rgba(200, 100, 50, 255),
    rgba(100, 200, 150, 128),
    255,
    "over",
    1.0,
  )
  assert_eq(out, 0xC28136FF)
}

///|
test "blend lighten single pixel" {
  let out = composite_pixel(
    rgba(200, 100, 50, 255),
    rgba(100, 200, 150, 128),
    255,
    "lite",
    1.0,
  )
  assert_eq(out, 0xC89664FF)
}

///|
test "unsupported blend key falls back to normal" {
  assert_false(blend_key_supported("diss"))
  assert_true(blend_key_supported("lddg"))
  assert_false(blend_key_supported("hue "))
  assert_eq(blend_channel("hue ", 0.2, 0.4), 0.4)
}

///|
test "opacity zero keeps destination" {
  let out = composite_pixel(
    rgba(10, 20, 30, 200),
    rgba(40, 50, 60, 255),
    0,
    "norm",
    1.0,
  )
  assert_eq(out, 0x0A141EC8)
}

///|
test "clip alpha scales source alpha" {
  let out = composite_pixel(
    rgba(0, 0, 0, 0),
    rgba(255, 255, 255, 255),
    255,
    "norm",
    0.0,
  )
  assert_eq(out, 0x00000000)
}

///|
test "mask alpha samples the offset rect and inverts bit 2" {
  let inverted = {
    index: 0,
    depth: 0,
    name: "Masked",
    id: 1,
    rect: { top: 1, left: 1, bottom: 4, right: 4, },
    blend_key: "norm",
    opacity: 255,
    visible: true,
    clipping: 0,
    channel_ids: [],
    channels: [],
    channel_data: [],
    section: 0,
    mask: Some({
      rect: { top: 2, left: 2, bottom: 3, right: 3, },
      default_color: 0,
      flags: 4,
    }),
  }
  let zero = { width: 1, height: 1, samples: [b'\x00'], }
  // The stored sample is 0; flags bit 2 turns it into full coverage.
  assert_eq(mask_alpha(inverted, Some(zero), 2, 2), 1.0)
  // Outside the mask rect, the default colour is inverted the same way.
  assert_eq(mask_alpha(inverted, Some(zero), 1, 1), 1.0)

  let plain = {
    index: 0,
    depth: 0,
    name: "Masked",
    id: 1,
    rect: { top: 1, left: 1, bottom: 4, right: 4, },
    blend_key: "norm",
    opacity: 255,
    visible: true,
    clipping: 0,
    channel_ids: [],
    channels: [],
    channel_data: [],
    section: 0,
    mask: Some({
      rect: { top: 2, left: 2, bottom: 3, right: 3, },
      default_color: 0,
      flags: 0,
    }),
  }
  let half = { width: 1, height: 1, samples: [b'\x80'], }
  assert_eq(mask_alpha(plain, Some(half), 2, 2), 128.0 / 255.0)
  assert_eq(mask_alpha(plain, Some(half), 1, 1), 0.0)
  let disabled = {
    index: 0,
    depth: 0,
    name: "Masked",
    id: 1,
    rect: { top: 1, left: 1, bottom: 4, right: 4, },
    blend_key: "norm",
    opacity: 255,
    visible: true,
    clipping: 0,
    channel_ids: [],
    channels: [],
    channel_data: [],
    section: 0,
    mask: Some({
      rect: { top: 2, left: 2, bottom: 3, right: 3, },
      default_color: 0,
      flags: 2,
    }),
  }
  assert_eq(mask_alpha(disabled, Some(zero), 2, 2), 1.0)
}
