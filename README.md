# psdlite

[![CI](https://github.com/cp15695540483/psdlite/actions/workflows/ci.yml/badge.svg)](https://github.com/cp15695540483/psdlite/actions/workflows/ci.yml)
[![License](https://img.shields.io/badge/license-Apache--2.0-blue.svg)](LICENSE)

纯 MoonBit 实现的 PSD/PSB **只读**解析库：自己读文件头、图层、通道，自己做 RLE 解码、图层合成和 PNG 编码（stored deflate），零 FFI、零第三方解码依赖。

依赖说明：唯一的依赖是官方扩展库 `moonbitlang/x`，只用于文件 IO（`read_file_to_bytes` / `write_bytes_to_file`）；解析、解压、合成与 PNG 编码链路不依赖任何第三方库，也不调用任何 C 代码。

## 目标

- 在 MoonBit 里直接读 `.psd` / `.psb`，不调用 C、不链接 libpsd。
- 覆盖常见 8 位 RGB / 灰度 / 索引色文件，输出 RGBA8 像素。
- 提供 `info`、`layers`、`composite`、`layer` 四个 CLI 子命令，便于脚本化验收。
- `composite` 结果直接编码为 PNG，方便与参考实现逐像素对拍。

## Non-goals

- 不写 PSD / 不修改文件，只读。
- 不支持 ZIP / ZIP-prediction 压缩通道（报 `UnsupportedFeature`）。
- 不支持 16/32 位深度、CMYK、Lab、双色调等色彩模式。
- 不做色彩管理（ICC 只读出字节数，不应用）。
- 不渲染图层蒙版、图层样式、调整层、智能对象、文字。
- 图层堆叠顺序按「记录自顶向下」实现（合成时从数组末尾向上累加）。该假设尚未用
  真实 Photoshop 导出的文件交叉验证：全部测试样本由仓库内同一生成器产出，
  无法自证顺序。若接入真实文件后发现上下颠倒，请以真实文件为准修正。

## 安装

```bash
moon add cp15695540483/psdlite
```

若模块尚未发布到 mooncakes.io，可在本仓库内直接用路径依赖开发。当前 0.1.0 版本尚未发布，因此 `moon add cp15695540483/psdlite` 在发布前会报 “module was not found in the registry”；本地复现示例可用 `moon.work` 把本模块与示例工程加入同一 workspace。

## CLI

三个命令都在仓库根目录执行（示例使用 `testdata/` 里的样本）。

### `info`

```bash
moon run cmd/main --target wasm-gc -- info testdata/rgb8.psd
```

输出 6 行：

```text
version=1
width=64
height=48
depth=8
color_mode=RGB
channels=3
```

`--verbose` 追加分辨率、ICC 字节数与资源条数：

```bash
moon run cmd/main --target wasm-gc -- info testdata/rgb8.psd --verbose
```

```text
version=1
width=64
height=48
depth=8
color_mode=RGB
channels=3
resolution=72.00 dpi
icc_bytes=0
resources=2
```

### `layers`

```bash
moon run cmd/main --target wasm-gc -- layers testdata/layers3.psd
```

```text
index=0 depth=0 name="Group A" id=2 rect=(0,0,0,0) blend=pass opacity=255 visible=true clipping=0
index=1 depth=1 name="Inner" id=3 rect=(8,8,24,24) blend=norm opacity=128 visible=false clipping=0
index=2 depth=0 name="Base" id=1 rect=(0,0,32,32) blend=diss opacity=255 visible=true clipping=0
```

### `composite`

```bash
moon run cmd/main --target wasm-gc -- composite testdata/layers3.psd -o out/layers3.png
```

成功时退出码 0，静默写盘；失败时打印 `error=<变体>: <细节>` 并以退出码 1 结束，例如：

```text
error=UnsupportedFeature: zip channel
```

### `layer`

```bash
moon run cmd/main --target wasm-gc -- layer testdata/rle8.psd --index 0 -o out/layer0.png
```

把指定图层（`--index`，按 `layers` 输出的 index）单独导出为 PNG，图层外的画布区域透明。分组层没有像素通道，对分组层导出会以 `InvalidValue` 退出 1，请选普通像素层。

## 库用法

```moonbit
fn main raise {
  let path = "testdata/layers3.psd"
  let file = try {
    @psdlite.PsdFile::from_file(path)
  } catch {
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
```

实跑输出：

```text
canvas=32x32
layers=3
- Group A id=2 rect=(0,0,0,0) blend=pass opacity=255 visible=true
- Inner id=3 rect=(8,8,24,24) blend=norm opacity=128 visible=false
- Base id=1 rect=(0,0,32,32) blend=diss opacity=255 visible=true
wrote read_layers.png (32x32)
```

注意：`examples/read_layers.mbt` 使用 `@fs`，需要在 `moon.pkg` 中 `import { "moonbitlang/x/fs" @fs }`，并在 `moon.mod` 中添加 `moonbitlang/x` 依赖。

主要 API：

- `PsdFile::from_file(path)` / `PsdFile::from_bytes(bytes)`
- `PsdFile::header()` → `Header`
- `PsdFile::layers()` → `Array[Layer]`（记录顺序，顶层在前）
- `PsdFile::composite(opts)` → `Rgba8Image`
- `PsdFile::layer_image(index)` → `Rgba8Image`
- `encode_png(image)` → `Bytes`
- `PsdError`：`BadSignature` / `UnsupportedVersion` / `Truncated` / `InvalidValue` / `UnsupportedFeature`

## 支持矩阵

| 项目 | 支持 | 说明 |
|---|---|---|
| 格式 | PSD (v1)、PSB (v2) | 版本字段 1/2 |
| 位深 | 8 bit | 其他深度报 `UnsupportedFeature` |
| 色彩模式 | RGB、Grayscale、Indexed | CMYK/Lab 等报 `UnsupportedFeature` |
| 通道压缩 | 原始 (0)、RLE (1) | ZIP (2/3) 报 `UnsupportedFeature`；PSB 的 RLE 行计数为 4 字节 |
| 图层 | 普通像素层、分组 | 分组只影响 `depth`，不展开合成 |
| 混合模式 | norm、mul、scrn、over、dark、lite、diff、lddg | 其余 key 回退 `norm` 并给 warning |
| 图层属性 | 名称（luni 优先）、id、矩形、不透明度、可见性、剪贴 | 蒙版通道不参与光栅 |
| 合并图像 | 读取并校验 | 合成始终由图层重新计算 |
| 输出 | RGBA8 → PNG（stored deflate） | 无滤波、无交错，CRC/Adler32 自校验 |

## 测试与样本

```bash
moon fmt --check
moon check --target wasm-gc --deny-warn
moon build --target wasm-gc
moon test --target wasm-gc
moon test --target js
```

`testdata/` 由 `tools/gen_fixtures.py` 生成（标准库 + Pillow 可选生成 ICC），`tools/crosscheck.py` 用 psd-tools 逐层逐像素对拍，`tools/compare_layers.py` 把 CLI `layers` 输出与 `expected.json` 逐字段比对，`tools/dump_png.py` 回读 PNG 校验 CRC 与像素哈希。

```bash
python tools/gen_fixtures.py
python tools/crosscheck.py
python tools/compare_layers.py
python tools/dump_png.py out/layers3.png --hash
```

## 许可证

Apache-2.0，见 [LICENSE](LICENSE)。
