///|
fn payload(words : Array[Byte]) -> Bytes {
  Bytes::from_array(words)
}

///|
fn decode_error(f : () -> ChannelData raise PsdError) -> String {
  try {
    ignore(f())
    "none"
  } catch {
    e => e.name()
  }
}

///|
test "raw channel" {
  let data = decode_channel(
    payload([b'\x00', b'\x00', b'\x01', b'\x02', b'\x03', b'\x04']),
    2,
    2,
    1,
  )
  assert_eq(data.samples.length(), 4)
  assert_eq(data.samples[3].to_int(), 4)
}

///|
test "rle zero row" {
  let data = decode_channel(
    payload([b'\x00', b'\x01', b'\x00', b'\x02', b'\xFD', b'\x00']),
    4,
    1,
    1,
  )
  assert_eq(data.samples[0].to_int(), 0)
  assert_eq(data.samples[3].to_int(), 0)
}

///|
test "rle repeated run" {
  let data = decode_channel(
    payload([b'\x00', b'\x01', b'\x00', b'\x02', b'\xFE', b'\xAA']),
    3,
    1,
    1,
  )
  assert_eq(data.samples.length(), 3)
  assert_eq(data.samples[0].to_int(), 0xAA)
  assert_eq(data.samples[2].to_int(), 0xAA)
}

///|
test "rle literal run" {
  let data = decode_channel(
    payload([
      b'\x00', b'\x01', b'\x00', b'\x04', b'\x02', b'\x01', b'\x02', b'\x03',
    ]),
    3,
    1,
    1,
  )
  assert_eq(data.samples[1].to_int(), 2)
}

///|
test "rle 128 is a no-op" {
  let data = decode_channel(
    payload([
      b'\x00', b'\x01', b'\x00', b'\x05', b'\x80', b'\x02', b'\x01', b'\x02', b'\x03',
    ]),
    3,
    1,
    1,
  )
  assert_eq(data.samples.length(), 3)
  assert_eq(data.samples[0].to_int(), 1)
}

///|
test "rle row longer than width" {
  assert_eq(
    decode_error(() => {
      decode_channel(
        payload([
          b'\x00', b'\x01', b'\x00', b'\x05', b'\x03', b'\x01', b'\x02', b'\x03',
          b'\x04',
        ]),
        3,
        1,
        1,
      )
    }),
    "InvalidValue",
  )
}

///|
test "rle counts do not match payload" {
  assert_eq(
    decode_error(() => {
      decode_channel(
        payload([b'\x00', b'\x01', b'\x00', b'\x02', b'\x01']),
        1,
        1,
        1,
      )
    }),
    "InvalidValue",
  )
}

///|
test "psb uses four byte row counts" {
  let data = decode_channel(
    payload([
      b'\x00', b'\x01', b'\x00', b'\x00', b'\x00', b'\x02', b'\x00', b'\x05',
    ]),
    1,
    1,
    2,
  )
  assert_eq(data.samples[0].to_int(), 5)
}

///|
test "zip channel" {
  // zlib.compress(bytes([1..8]))
  let zip = hex_bytes("789c63646266616563e7000000800025")
  let data = decode_channel(payload([b'\x00', b'\x02']) + zip, 4, 2, 1)
  assert_eq(data.samples[0].to_int(), 1)
  assert_eq(data.samples[7].to_int(), 8)
}

///|
test "zip channel with prediction" {
  // zlib.compress of per-row deltas [1,1,1,1,5,1,1,1]
  let zip = hex_bytes("789c6364646464056200003c000d")
  let data = decode_channel(payload([b'\x00', b'\x03']) + zip, 4, 2, 1)
  assert_eq(data.samples[0].to_int(), 1)
  assert_eq(data.samples[4].to_int(), 5)
  assert_eq(data.samples[7].to_int(), 8)
}

///|
test "unknown compression rejected" {
  assert_eq(
    decode_error(() => decode_channel(payload([b'\x00', b'\x04']), 2, 2, 1)),
    "InvalidValue",
  )
}

///|
test "raw channel truncated" {
  assert_eq(
    decode_error(() => {
      decode_channel(payload([b'\x00', b'\x00', b'\x01']), 2, 2, 1)
    }),
    "Truncated",
  )
}
