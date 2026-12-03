///|
test "blend multiply single pixel" {
  let out = composite_pixel(
    rgba(200, 100, 50, 255),
    rgba(100, 200, 150, 128),
    255,
    "mul ",
    1.0,
  )
  assert_eq(out, 0xEF8B41FF)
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
  assert_eq(out, 0xFFD388FF)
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
  assert_eq(out, 0xFFB350FF)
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
  assert_eq(out, 0xFFC87DFF)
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
