# psdlite

[![CI](https://github.com/cp15695540483/psdlite/actions/workflows/ci.yml/badge.svg)](https://github.com/cp15695540483/psdlite/actions/workflows/ci.yml)
[![License](https://img.shields.io/badge/license-Apache--2.0-blue.svg)](LICENSE)

纯 MoonBit 实现的 PSD/PSB **只读**解析库：自己读文件头、图层、通道与合并图像，自己做 RLE 解码、zlib inflate、图层合成和 PNG 编码，零 FFI、零第三方解码依赖。

依赖说明：唯一的依赖是官方扩展库 `moonbitlang/x`，只用于文件 IO（`read_file_to_bytes` / `write_bytes_to_file`）；解析、解压、合成与 PNG 编码链路不依赖任何第三方库，也不调用任何 C 代码。

## 目标

- 在 MoonBit 里直接读 `.psd` / `.psb`，不调用 C、不链接 libpsd。
- 覆盖常见 8/16 位 RGB / 灰度 / 索引色 / CMYK 文件，统一输出 RGBA8 像素。
- 支持真实 Photoshop 文件的通道压缩：原始、RLE、ZIP（compression 2/3），含 16 位 ZIP-prediction。
- 提供 `info`、`layers`、`composite`、`layer` 四个 CLI 子命令，便于脚本化验收。
- `composite` 结果直接编码为 PNG，方便与参考实现逐像素对拍。

## Non-goals

- 不写 PSD / 不修改文件，只读。
- 支持 8/16 位、RGB/灰度/索引/CMYK；不支持 32 位、Lab、双色调、ICC 色彩管理。
- CMYK 用 `R = 255 - min(255, C + K)` 的纯数学转换，不做 ICC 色彩管理。
- 不渲染图层样式、调整层、智能对象、文字；但这些附加信息块会被识别，
  并在 `warnings()` 里给出 `layer <name>: <feature> present but not rendered`。
- 图层像素蒙版参与 `composite`（含启用/禁用与 flags bit2 反相）；矢量蒙版、蒙版密度与羽化参数不参与合成。
- 除分辨率、alpha 名、ICC 与合并图像外，不做其他资源块的语义解析。

## 安装

```bash
moon add cp15695540483/psdlite
```

当前版本在 `moon.mod` 中声明，发布后即可从 mooncakes.io 拉取。在本仓库内开发可直接用路径依赖，或参考 `examples/` 的 `moon.work` 配置。

## CLI

四个命令都在仓库根目录执行（示例使用 `testdata/` 里的样本）。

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

`--verbose` 追加分辨率、ICC 字节数、资源条数与是否存在合并图像：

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
merged=yes
```

### `layers`

```bash
moon run cmd/main --target wasm-gc -- layers testdata/layers3.psd
```

```text
index=0 depth=0 name="Base" id=1 rect=(0,0,32,32) blend=diss opacity=255 visible=true clipping=0
index=1 depth=0 name="Group A" id=2 rect=(0,0,0,0) blend=pass opacity=255 visible=true clipping=0
index=2 depth=1 name="Inner" id=3 rect=(8,8,24,24) blend=norm opacity=128 visible=false clipping=0
```

记录顺序为**自底向上**：`index=0` 是文件中最先出现、也是合成时最先铺上画布的层。

### `composite`

```bash
moon run cmd/main --target wasm-gc -- composite testdata/layers3.psd -o out/layers3.png
```

成功时退出码 0，静默写盘；失败时打印 `error=<变体>: <细节>` 并以退出码 1 结束，例如：

```text
$ moon run cmd/main --target wasm-gc -- info README.md
error=BadSignature: # ps
```

加 `--fast` 时若文件带合并图像段，直接输出 Photoshop 存好的整图，跳过图层合成：

```bash
moon run cmd/main --target wasm-gc -- composite testdata/layers3.psd -o out/layers3_fast.png --fast
```

默认画布背景：有启用的图层蒙版时为透明白（与 psd-tools 的默认背景一致）；否则有 alpha 通道时透明黑，否则不透明黑。需要固定背景时传 `--background RRGGBBAA`，例如 `--background 00000000` 强制透明底：

```bash
moon run cmd/main --target wasm-gc -- composite testdata/outside.psd -o out/outside.png
moon run cmd/main --target wasm-gc -- composite testdata/outside.psd -o out/outside_transparent.png --background 00000000
```

### `layer`

```bash
moon run cmd/main --target wasm-gc -- layer testdata/rle8.psd --index 0 -o out/layer0.png
```

把指定图层（`--index`，按 `layers` 输出的 index）单独导出为 PNG，图层外的画布区域透明。分组层没有像素通道，对分组层导出会以 `InvalidValue` 退出 1，请选普通像素层。

加 `--mask` 导出该图层的蒙版（不透明灰度 PNG，尺寸取蒙版矩形）；图层没有蒙版时以 `InvalidValue: layer has no mask` 退出 1：

```bash
moon run cmd/main --target wasm-gc -- layer testdata/masked.psd --index 0 --mask -o out/mask.png
```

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
- Base id=1 rect=(0,0,32,32) blend=diss opacity=255 visible=true
- Group A id=2 rect=(0,0,0,0) blend=pass opacity=255 visible=true
- Inner id=3 rect=(8,8,24,24) blend=norm opacity=128 visible=false
wrote read_layers.png (32x32)
```

注意：`examples/read_layers.mbt` 使用 `@fs`，需要在 `moon.pkg` 中 `import { "moonbitlang/x/fs" @fs }`，并在 `moon.mod` 中添加 `moonbitlang/x` 依赖。

主要 API：

- `PsdFile::from_file(path)` / `PsdFile::from_bytes(bytes)`
- `PsdFile::header()` → `Header`
- `PsdFile::layers()` → `Array[Layer]`（记录顺序，最底层在前）
- `PsdFile::composite(opts)` → `Rgba8Image`
- `PsdFile::composite_fast()` → `Rgba8Image`，有合并图时直接返回，否则回退 `composite`
- `PsdFile::merged_image()` → `Rgba8Image?`
- `PsdFile::has_merged_image()` → `Bool`
- `PsdFile::layer_image(index)` → `Rgba8Image`
- `PsdFile::mask_image(index)` → `Rgba8Image`（不透明灰度）
- `Layer::mask()` → `LayerMask?`
- `encode_png(image)` → `Bytes`
- `PsdError`：`BadSignature` / `UnsupportedVersion` / `Truncated` / `InvalidValue` / `UnsupportedFeature`

## 支持矩阵

| 项目 | 支持 | 说明 |
|---|---|---|
| 格式 | PSD (v1)、PSB (v2) | 版本字段 1/2 |
| 位深 | 8 bit、16 bit | 16 位按大端 u16 读取并 `>> 8` 归一化；32 位报 `UnsupportedFeature` |
| 色彩模式 | RGB、Grayscale、Indexed、CMYK | 32 位/Lab/双色调等报 `UnsupportedFeature`；CMYK 为朴素 `C+K` 转换 |
| 通道压缩 | 原始 (0)、RLE (1)、ZIP (2)、ZIP-prediction (3) | ZIP 为自带 RFC 1950/1951 inflater；PSB 的 RLE 行计数为 4 字节；16 位预测按 u16 样本还原 |
| 图层 | 普通像素层、分组 | 分组按 `lsct` 树递归合成：`pass` 直通，其余先合成子树再按组级 key/不透明度混回父层 |
| 混合模式 | 28 种 PSD key：`norm` `mul ` `scrn` `over` `dark` `lite` `diff` `lddg` `diss` `idiv` `lbrn` `dkCl` `div ` `lgCl` `sLit` `hLit` `vLit` `lLit` `pLit` `hMix` `smud` `fsub` `fdiv` `hue ` `sat ` `colr` `lum ` `pass` | 未列出的 key 回退 `norm` 并给 warning；`diss`（Dissolve）是随机散布，按 `norm` 近似 |
| 图层属性 | 名称（luni 优先）、id、矩形、不透明度、可见性、剪贴、蒙版 | 像素蒙版参与合成；矢量蒙版/密度/羽化不参与 |
| 合并图像 | 读取并解码 | `merged_image()` / `composite_fast()`；`composite` 仍由图层重新计算 |
| 图层顺序 | 记录自底向上 | 已用真实 `2layers.psd` 的合并图验证，`tools/verify_order.py` 可复跑 |
| 输出 | RGBA8 → PNG（stored deflate） | 无滤波、无交错，CRC/Adler32 自校验 |

## 测试与样本

```bash
moon fmt --check
moon check --target wasm-gc --deny-warn
moon build --target wasm-gc
moon test --target wasm-gc
moon test --target js
```

`testdata/` 由 `tools/gen_fixtures.py` 生成（纯标准库，Pillow 仅用于可选的 ICC 字节），`tools/crosscheck.py` 用 psd-tools 逐层、逐通道、逐像素对拍，`tools/compare_layers.py` 把 CLI `layers` 输出与 `expected.json` 逐字段比对，`tools/dump_png.py` 回读 PNG 校验 CRC 与像素哈希，`tools/verify_order.py` 用合并图自证图层顺序。

```bash
python tools/gen_fixtures.py
python tools/crosscheck.py
python tools/compare_layers.py
python tools/verify_order.py testdata/flat.psd
python tools/dump_png.py out/layers3.png --hash
```

## 许可证

Apache-2.0，见 [LICENSE](LICENSE)。
