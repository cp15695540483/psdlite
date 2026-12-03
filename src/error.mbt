///|
/// PsdError: every parsing failure carries a locating payload.
pub suberror PsdError {
  BadSignature(String)
  UnsupportedVersion(Int32)
  UnsupportedFeature(String)
  Truncated(Int32)
  InvalidValue(String, Int32)
}

///|
/// Stable variant name used by the CLI (`error=<name>: <detail>`).
pub fn PsdError::name(self : PsdError) -> String {
  match self {
    BadSignature(_) => "BadSignature"
    UnsupportedVersion(_) => "UnsupportedVersion"
    UnsupportedFeature(_) => "UnsupportedFeature"
    Truncated(_) => "Truncated"
    InvalidValue(_, _) => "InvalidValue"
  }
}

///|
/// Human readable detail for the CLI.
pub fn PsdError::detail(self : PsdError) -> String {
  match self {
    BadSignature(s) => s
    UnsupportedVersion(v) => "version=\{v}"
    UnsupportedFeature(s) => s
    Truncated(pos) => "truncated at \{pos}"
    InvalidValue(field, pos) => "\{field} at \{pos}"
  }
}

///|
/// Constructors re-exported for other packages (suberror variants cannot be
/// built outside the defining package).
pub fn PsdError::bad_signature(sig : String) -> PsdError {
  BadSignature(sig)
}

///|
pub fn PsdError::unsupported_version(version : Int32) -> PsdError {
  UnsupportedVersion(version)
}

///|
pub fn PsdError::unsupported_feature(what : String) -> PsdError {
  UnsupportedFeature(what)
}

///|
pub fn PsdError::truncated(pos : Int32) -> PsdError {
  Truncated(pos)
}

///|
pub fn PsdError::invalid_value(field : String, pos : Int32) -> PsdError {
  InvalidValue(field, pos)
}
