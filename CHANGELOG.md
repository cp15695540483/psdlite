# Changelog

## 0.2.0

真实文件可用性补全：

- 新增自带 zlib/deflate 解码（`src/inflate.mbt`），支持 compression 2（ZIP）与 3（ZIP + 水平差分预测）的图层通道与合并图像。
- 解析 Image Data Section，新增 `PsdFile::merged_image()`、`has_merged_image()`、`composite_fast()`；CLI `composite --fast` 可直接输出合并图。
- 解析图层蒙版块，新增 `Layer::mask()` 与 `PsdFile::mask_image(index)`；CLI `layer --mask` 导出不透明灰度 PNG。
- 修正图层合成顺序为 PSD 记录的**自底向上**，并补 `composite_pixel` 的 source-over alpha 项；用真实 `2layers.psd` 的合并图逐像素自证（`tools/verify_order.py`，ratio=0，最大通道差 1）。
- 新增 `tools/verify_order.py`、`zippred8.psd`、`flat.psd`、`masked.psd` 与对应交叉核对项。
- `moon.mod` 描述改为「零第三方解码依赖」，明确唯一依赖是官方 `moonbitlang/x`（仅文件 IO）。
- 测试 89 条（wasm-gc / js 双目标）；`tools/crosscheck.py` 的 10 份样本中 9 份与 psd-tools 逐字节/逐像素一致，`psb8.psb` 因 psd-tools 不支持 PSB 而跳过。

## 0.1.0

首个可交付版本（纯 MoonBit、零 FFI、零第三方解码依赖）：

- 解析 PSD（v1）与 PSB（v2）文件头、色彩模式数据、图像资源段、图层与蒙版信息段。
- 通道解码：原始与 PackBits RLE（PSD 2 字节行计数，PSB 4 字节）。
- 图层光栅化：RGB / 灰度 / 索引色 → RGBA8，支持缺通道降级与 warning。
- 图层合成：`norm`、`mul `、`scrn`、`over`、`dark`、`lite`、`diff`、`lddg`，其余回退 `norm`；支持不透明度、可见性、剪贴与背景色。
- 零依赖 PNG 编码器（stored deflate，CRC32/Adler32 自校验）。
- CLI：`info`（含 `--verbose`）、`layers`、`composite`、`layer`。
- 七份自造样本与 `expected.json`，psd-tools 交叉核对脚本与 PNG 回读脚本。
- 76 条单元/黑盒测试，wasm-gc 与 js 双目标全绿。
