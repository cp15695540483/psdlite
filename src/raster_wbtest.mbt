///|
fn rgb_header() -> Header {
  {
    version: 1,
    channels: 3,
    width: 1,
    height: 1,
    depth: 8,
    color_mode: 3,
    color_mode_name: "RGB",
  }
}

///|
fn single_channel_layer(id : Int32, value : Byte) -> Layer {
  {
    index: 0,
    depth: 0,
    name: "L",
    id: 1,
    rect: { top: 0, left: 0, bottom: 1, right: 1, },
    blend_key: "norm",
    opacity: 255,
    visible: true,
    clipping: 0,
    channel_ids: [id],
    channels: [{ id, length: 3, }],
    channel_data: [Bytes::from_array([b'\x00', b'\x00', value])],
    section: 0,
    mask: None,
  }
}

///|
test "raster missing green warns" {
  let warnings : Array[String] = []
  let img = raster_layer(
    single_channel_layer(0, b'\x11'),
    rgb_header(),
    [],
    warnings,
  )
  assert_eq(img.get(0, 0), 0x110000FF)
  assert_eq(warnings.length(), 2)
  assert_eq(warnings[0], "layer L: missing G channel")
  assert_eq(warnings[1], "layer L: missing B channel")
}

///|
test "raster missing alpha defaults to opaque" {
  let warnings : Array[String] = []
  let img = raster_layer(
    single_channel_layer(0, b'\x11'),
    rgb_header(),
    [],
    warnings,
  )
  assert_eq((img.get(0, 0) & 0xFF).reinterpret_as_int(), 255)
}

///|
test "raster indexed palette" {
  let header = {
    version: 1,
    channels: 1,
    width: 1,
    height: 1,
    depth: 8,
    color_mode: 2,
    color_mode_name: "Indexed",
  }
  let palette = [{ r: 10, g: 20, b: 30, }, { r: 40, g: 50, b: 60, }]
  let warnings : Array[String] = []
  let img = raster_layer(
    single_channel_layer(0, b'\x01'),
    header,
    palette,
    warnings,
  )
  assert_eq(img.get(0, 0), 0x28323CFF)
}

///|
test "raster grayscale" {
  let header = {
    version: 1,
    channels: 1,
    width: 1,
    height: 1,
    depth: 8,
    color_mode: 1,
    color_mode_name: "Grayscale",
  }
  let warnings : Array[String] = []
  let img = raster_layer(single_channel_layer(0, b'\x7F'), header, [], warnings)
  assert_eq(img.get(0, 0), 0x7F7F7FFF)
}
