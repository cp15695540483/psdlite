///|
fn nibble(unit : UInt16) -> Int32 {
  let value = unit.to_int()
  if value >= 97 {
    value - 87
  } else if value >= 65 {
    value - 55
  } else {
    value - 48
  }
}

///|
fn hex_bytes(hex : String) -> Bytes {
  let units = hex.code_units()
  let out : Array[Byte] = []
  let mut i = 0
  while i + 1 < units.length() {
    out.push(((nibble(units[i]) << 4) | nibble(units[i + 1])).to_byte())
    i = i + 2
  }
  Bytes::from_array(out)
}

///|
fn inflate_error(data : Bytes, limit : Int32) -> String {
  try {
    ignore(inflate_zlib(data, limit))
    "none"
  } catch {
    e => e.name()
  }
}

///|
test "inflate fixed huffman" {
  // zlib.compress(b"hello hello hello world", level=1) with Z_FIXED.
  let data = hex_bytes("7801cb48cdc9c957c84022cbf38b725200687d08c5")
  assert_eq(
    inflate_zlib(data, 64),
    hex_bytes("68656c6c6f2068656c6c6f2068656c6c6f20776f726c64"),
  )
}

///|
test "inflate stored block" {
  let data = hex_bytes(
    "7801011700e8ff68656c6c6f2068656c6c6f2068656c6c6f20776f726c64687d08c5",
  )
  assert_eq(
    inflate_zlib(data, 64),
    hex_bytes("68656c6c6f2068656c6c6f2068656c6c6f20776f726c64"),
  )
}

///|
test "inflate dynamic huffman" {
  // 400 bytes of (i*37+11)%251, the shape a real channel takes.
  let data = hex_bytes(
    "78dae33608ad9a7fe4a5b0456cd3f2331fa51d52bbd65ff9a9ec913b69fb1d36ed80d259fb9ff01947d42e3afe46cc3aa175d5f92f72ce19bd9bae33aa79174cdd759f532fb862eea1e78266d10d4b4fbd97b44bee587be9bba25bf684adb75834fd8a67ec7dc4631856bde0e82b11cbb8e615673fc938a6756fb8fa4bc5336ff28ebbec3a8165b30f3ce53789ac5b7ce2adb84d62dbea0b5fe55d32fb36df6052f7299cb6fb01977e48e5bcc32f84cc631a979dfe20659fd2b9eef20f25f79c89db6eb36af997ccdcf798d728bc66e1b1d7a256f12d2bcf7d96754aefd9788d41d52b7fcace7b1cba41e5730e3e13308daa5f72f29d846d52fb9a8bdf145cb3fab7dc64d6f02d9abee721f760f43a009b83c3fa",
  )
  let out = inflate_zlib(data, 400)
  assert_eq(out.length(), 400)
  assert_eq(out[0].to_int(), 11)
  assert_eq(out[1].to_int(), 48)
  assert_eq(out[399].to_int(), 216)
}

///|
test "inflate long match" {
  let data = hex_bytes("78da73741c05a360140c770000890cfde9")
  let out = inflate_zlib(data, 1000)
  assert_eq(out.length(), 1000)
  assert_eq(out[999].to_int(), 65)
}

///|
test "inflate rejects bad header" {
  assert_eq(inflate_error(hex_bytes("0000"), 8), "InvalidValue")
  assert_eq(inflate_error(hex_bytes("78"), 8), "Truncated")
  assert_eq(inflate_error(hex_bytes("7802"), 8), "InvalidValue")
}

///|
test "inflate rejects truncated stream" {
  // Cut mid-block, before the final symbol: the decoder must not return.
  let outcome = inflate_error(hex_bytes("78da73741c05a36014"), 1000)
  assert_true(outcome != "none")
}

///|
test "inflate enforces output limit" {
  let data = hex_bytes("78da73741c05a360140c770000890cfde9")
  assert_eq(inflate_error(data, 999), "InvalidValue")
}

///|
test "undo prediction is per row" {
  let data = Bytes::from_array([b'\x01', b'\x01', b'\x05', b'\x01'])
  let out = undo_prediction(data, 2, 2)
  assert_eq(out[0].to_int(), 1)
  assert_eq(out[1].to_int(), 2)
  assert_eq(out[2].to_int(), 5)
  assert_eq(out[3].to_int(), 6)
}
