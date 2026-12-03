///|
/// Minimal example: read a PSD, print its layer stack, composite it and
/// write the result as PNG.
fn main raise {
  let path = "testdata/layers3.psd"
  let file = @psdlite.PsdFile::from_file(path) catch {
    err => {
      println("error=\{err.name()}: \{err.detail()}")
      return
    }
  }
  let header = file.header()
  println("canvas=\{header.width}x\{header.height}")
  let layers = file.layers()
  println("layers=\{layers.length()}")
  for layer in layers {
    println(
      "- \{layer.name} id=\{layer.id} rect=(\{layer.rect.top},\{layer.rect.left},\{layer.rect.bottom},\{layer.rect.right}) blend=\{layer.blend_key} opacity=\{layer.opacity} visible=\{layer.visible}",
    )
  }
  let image = file.composite(@psdlite.CompositeOptions::default())
  let png = @psdlite.encode_png(image)
  @fs.write_bytes_to_file("read_layers.png", png)
  println("wrote read_layers.png (\{image.width}x\{image.height})")
}
