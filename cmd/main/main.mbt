///|
fn main {
  let argv = @env.args()
  let code = run(argv)
  if code != 0 {
    @env.exit(code)
  }
}

///|
/// `moon run` prepends the runtime and the script/wasm path to argv; drop
/// them so both `js` and `wasm-gc` targets see the same arguments.
fn strip_program(argv : Array[String]) -> Array[String] {
  let out : Array[String] = []
  let mut i = 0
  while i < argv.length() &&
        (
          argv[i].has_suffix(".exe") ||
          argv[i].has_suffix(".js") ||
          argv[i].has_suffix(".wasm")
        ) {
    i = i + 1
  }
  while i < argv.length() {
    out.push(argv[i])
    i = i + 1
  }
  out
}

///|
/// Emit to stdout everywhere, and additionally to stderr where the backend
/// supports it. The wasm-gc runtime maps `eprintln` onto stdout (core's own
/// console.mbt documents this), so calling both there would duplicate the
/// message instead of reaching stderr.
#cfg(target="wasm-gc")
fn report_error(msg : String) -> Unit {
  println(msg)
}

///|
#cfg(not(target="wasm-gc"))
fn report_error(msg : String) -> Unit {
  println(msg)
  eprintln(msg)
}

///|
fn run(argv : Array[String]) -> Int32 {
  let args = strip_program(argv)
  try {
    dispatch(args)
    0
  } catch {
    @psdlite.PsdError::BadSignature(msg) => {
      report_error("error=BadSignature: \{msg}")
      1
    }
    @psdlite.PsdError::UnsupportedVersion(v) => {
      report_error("error=UnsupportedVersion: version=\{v}")
      1
    }
    @psdlite.PsdError::UnsupportedFeature(what) => {
      report_error("error=UnsupportedFeature: \{what}")
      1
    }
    @psdlite.PsdError::Truncated(pos) => {
      report_error("error=Truncated: truncated at \{pos}")
      1
    }
    @psdlite.PsdError::InvalidValue(field, pos) => {
      report_error("error=InvalidValue: \{field} at \{pos}")
      1
    }
  }
}

///|
fn usage() -> @psdlite.PsdError {
  @psdlite.PsdError::invalid_value(
    "usage: psdlite info|layers|composite|layer <file>", 0,
  )
}

///|
fn dispatch(argv : Array[String]) -> Unit raise @psdlite.PsdError {
  if argv.length() == 0 {
    raise usage()
  }
  let first = argv[0]
  let is_command = first == "info" ||
    first == "layers" ||
    first == "composite" ||
    first == "layer"
  let command = if is_command { first } else { "info" }
  let rest = if is_command && 1 < argv.length() {
    argv.clamped_view(start=1, end=argv.length())
  } else {
    argv.clamped_view(start=0, end=argv.length())
  }
  match command {
    "info" => info_command(rest)
    "layers" => layers_command(rest)
    "composite" => composite_command(rest)
    "layer" => layer_command(rest)
    _ => raise usage()
  }
}

///|
fn require_file(args : ArrayView[String]) -> String raise @psdlite.PsdError {
  if args.length() == 0 {
    raise usage()
  }
  args[0]
}

///|
fn info_command(args : ArrayView[String]) -> Unit raise @psdlite.PsdError {
  let path = require_file(args)
  let verbose = find_flag(args, "--verbose")
  let psd = @psdlite.PsdFile::from_file(path)
  let h = psd.header()
  println("version=\{h.version}")
  println("width=\{h.width}")
  println("height=\{h.height}")
  println("depth=\{h.depth}")
  println("color_mode=\{h.color_mode_name}")
  println("channels=\{h.channels}")
  if verbose {
    println("resolution=\{psd.resolution_text()}")
    println("icc_bytes=\{psd.icc_bytes()}")
    println("resources=\{psd.resource_count()}")
    println("merged=\{if psd.has_merged_image() { "yes" } else { "no" }}")
    let warnings = psd.warnings()
    for w in warnings {
      println("warning=\{w}")
    }
  }
}

///|
fn layers_command(args : ArrayView[String]) -> Unit raise @psdlite.PsdError {
  let path = require_file(args)
  let psd = @psdlite.PsdFile::from_file(path)
  for layer in psd.layers() {
    let visible = if layer.visible { "true" } else { "false" }
    println(
      "index=\{layer.index} depth=\{layer.depth} name=\"\{layer.name}\" id=\{layer.id} rect=(\{layer.rect.top},\{layer.rect.left},\{layer.rect.bottom},\{layer.rect.right}) blend=\{layer.blend_key} opacity=\{layer.opacity} visible=\{visible} clipping=\{layer.clipping}",
    )
  }
}

///|
fn find_flag(args : ArrayView[String], flag : String) -> Bool {
  let mut found = false
  for a in args {
    if a == flag {
      found = true
    }
  }
  found
}

///|
fn find_option(args : ArrayView[String], name : String) -> String? {
  let mut value : String? = None
  let mut i = 0
  while i + 1 < args.length() {
    if args[i] == name {
      value = Some(args[i + 1])
      i = i + 1
    }
    i = i + 1
  }
  value
}

///|
fn composite_command(args : ArrayView[String]) -> Unit raise @psdlite.PsdError {
  let path = require_file(args)
  let out = match find_option(args, "-o") {
    Some(v) => v
    None => raise usage()
  }
  let background = find_option(args, "--background")
  let visible = !find_flag(args, "--no-hidden")
  let clipping = !find_flag(args, "--no-clipping")
  let fast = find_flag(args, "--fast")
  let opts = match background {
    Some(v) => @psdlite.CompositeOptions::make(parse_rgba(v), visible, clipping)
    None => @psdlite.CompositeOptions::auto(visible, clipping)
  }
  let psd = @psdlite.PsdFile::from_file(path)
  let img = if fast { psd.composite_fast() } else { psd.composite(opts) }
  write_png(out, img)
}

///|
fn layer_command(args : ArrayView[String]) -> Unit raise @psdlite.PsdError {
  let path = require_file(args)
  let index = match find_option(args, "--index") {
    Some(v) => parse_int(v)
    None => raise usage()
  }
  let out = match find_option(args, "-o") {
    Some(v) => v
    None => raise usage()
  }
  let want_mask = find_flag(args, "--mask")
  let psd = @psdlite.PsdFile::from_file(path)
  let img = if want_mask {
    match psd.mask_image(index) {
      Some(mask) => mask
      None => raise @psdlite.PsdError::invalid_value("layer has no mask", index)
    }
  } else {
    psd.layer_image(index)
  }
  write_png(out, img)
}

///|
fn write_png(
  path : String,
  img : @psdlite.Rgba8Image,
) -> Unit raise @psdlite.PsdError {
  let bytes = @psdlite.encode_png(img)
  @fs.write_bytes_to_file(path, bytes) catch {
    IOError(msg) =>
      raise @psdlite.PsdError::invalid_value("cannot write \{path}: \{msg}", 0)
  }
}

///|
fn parse_int(text : String) -> Int32 raise @psdlite.PsdError {
  let chars = text.to_array()
  if chars.length() == 0 {
    raise @psdlite.PsdError::invalid_value("number", 0)
  }
  let mut i = 0
  let mut negative = false
  if chars[0] == '-' {
    negative = true
    i = 1
  }
  let mut value = 0
  while i < chars.length() {
    let c = chars[i].to_int()
    if c < 48 || c > 57 {
      raise @psdlite.PsdError::invalid_value("number", i)
    }
    value = value * 10 + (c - 48)
    i = i + 1
  }
  if negative {
    -value
  } else {
    value
  }
}

///|
fn hex_digit(c : Char) -> Int32 raise @psdlite.PsdError {
  let v = c.to_int()
  if v >= 48 && v <= 57 {
    v - 48
  } else if v >= 65 && v <= 70 {
    v - 55
  } else if v >= 97 && v <= 102 {
    v - 87
  } else {
    raise @psdlite.PsdError::invalid_value("hex colour", 0)
  }
}

///|
/// `RRGGBBAA` -> `0xRRGGBBAA`.
fn parse_rgba(text : String) -> UInt32 raise @psdlite.PsdError {
  let chars = text.to_array()
  if chars.length() != 8 {
    raise @psdlite.PsdError::invalid_value("background (expected RRGGBBAA)", 0)
  }
  let r = hex_digit(chars[0]) * 16 + hex_digit(chars[1])
  let g = hex_digit(chars[2]) * 16 + hex_digit(chars[3])
  let b = hex_digit(chars[4]) * 16 + hex_digit(chars[5])
  let a = hex_digit(chars[6]) * 16 + hex_digit(chars[7])
  @psdlite.rgba(r, g, b, a)
}
