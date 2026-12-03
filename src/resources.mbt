///|
/// Image Resources Section. Only three resource ids are interpreted; every
/// other entry is skipped safely and noted as a warning.
pub struct ImageResources {
  count : Int32
  resolution : Double
  resolution_unit : Int32
  icc_profile : Bytes
  alpha_names : Array[String]
  warnings : Array[String]
}

///|
pub fn parse_resources(r : ByteReader) -> ImageResources raise PsdError {
  let section_length = r.read_u32()
  r.set_limit(section_length)
  let mut count = 0
  let mut resolution = 72.0
  let mut resolution_unit = 1
  let mut icc_profile = Bytes::make(0, b'\x00')
  let alpha_names : Array[String] = []
  let warnings : Array[String] = []
  while r.remaining() > 0 {
    if r.remaining() < 12 {
      warnings.push("resource section: trailing \{r.remaining()} bytes skipped")
      break
    }
    let entry_start = r.pos
    let signature = r.read_string4()
    if signature != "8BIM" {
      warnings.push("resource section: bad signature at \{entry_start}")
      break
    }
    let id = r.read_u16()
    let name = r.read_pascal_string_padded(2)
    ignore(name)
    let size = r.read_u32()
    let data_start = r.pos
    if data_start + size > r.limit {
      warnings.push("resource \{id}: length exceeds section")
      break
    }
    count = count + 1
    let after = data_start + size
    if id == 1005 {
      r.set_limit(size)
      let parsed = try {
        let h_res = r.read_fixed_16_16()
        let h_unit = r.read_u16()
        let w_unit = r.read_u16()
        let v_res = r.read_fixed_16_16()
        ignore(v_res)
        Some((h_res, h_unit, w_unit))
      } catch {
        _ => None
      }
      match parsed {
        Some(t) => {
          let (h, unit, w) = t
          resolution = h
          resolution_unit = unit
          ignore(w)
        }
        None => warnings.push("resource 1005: malformed ResolutionInfo")
      }
      r.restore_limit()
    } else if id == 1039 {
      icc_profile = r.peek(data_start, after)
    } else if id == 1006 {
      r.set_limit(size)
      while r.remaining() > 0 {
        let parsed = Some(r.read_pascal_string_padded(2)) catch { _ => None }
        match parsed {
          Some(n) => alpha_names.push(n)
          None => {
            warnings.push("resource 1006: malformed alpha channel names")
            break
          }
        }
      }
      r.restore_limit()
    } else {
      warnings.push("resource section: unknown resource \{id}")
    }
    r.seek_to(after)
  }
  r.restore_limit()
  { count, resolution, resolution_unit, icc_profile, alpha_names, warnings, }
}

///|
pub fn ImageResources::resolution_text(self : ImageResources) -> String {
  let unit = if self.resolution_unit == 2 { "ppcm" } else { "dpi" }
  let scaled = (self.resolution * 100.0).round().to_int()
  let whole = scaled / 100
  let frac = scaled % 100
  let frac_text = if frac < 10 { "0\{frac}" } else { "\{frac}" }
  "\{whole}.\{frac_text} \{unit}"
}
