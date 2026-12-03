# Changelog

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
