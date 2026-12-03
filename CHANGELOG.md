# Changelog

## 0.4.0

- 混合模式从 8 种扩展到 PSD 规范的 28 种 key：新增 `idiv` `lbrn` `dkCl` `div ` `lgCl` `sLit`
  `hLit` `vLit` `lLit` `pLit` `hMix` `smud` `fsub` `fdiv` `hue ` `sat ` `colr` `lum `；并修正原先
  把 `diss` 当作除法、把 `subtr`/`blend`/`add `/`excl` 当作规范 key 的映射错误。
- `diss`（Dissolve）是随机散布而非可分离公式，按 `norm` 近似并在文档标注。
- 分组按 `lsct` 树递归合成：`pass` 直通，其余先合成子树再按组级混合模式与不透明度混回父层。
  新增 `groupmul.psd`、`groupop.psd`，与 psd-tools 逐像素一致。
- 识别图层样式、调整层、智能对象、文字、矢量蒙版等未渲染的附加信息块，以 warning 报告
  （`layer <name>: <feature> present but not rendered`），不再静默丢弃；新增 `effect.psd` 覆盖。
- 测试 104 条，wasm-gc / js / native 三目标全绿。

## 0.3.2

- 修复图层像素蒙版不参与 `composite`：`raster_layer` 额外解码 channel id `-2` 的灰度
  蒙版，`composite` 按蒙版矩形采样并把 `alpha *= mask_value / 255`；支持 flags bit2
  反相、蒙版矩形与图层矩形不一致时的默认色填充，剪贴基底缓存也计入蒙版 alpha。
- `masked.psd` 的 `(0,0)` 输出 `(255,255,255,0)`、`(5,5)` 输出 `(200,100,50,255)`；
  与 psd-tools 1.27 `composite(ignore_preview=True)` 的 120 个像素逐通道一致
  （容差 1），`composite_sha256` 已加入 `expected.json`。
- 有启用蒙版的文档默认画布背景改为透明白，与 psd-tools 默认背景一致；无蒙版文档
  保持原有的透明/不透明黑逻辑。
- 测试 100 条（wasm-gc / js 双目标）；`tools/crosscheck.py` 覆盖 16 份样本，
  全部通过。

## 0.4.0

- 混合模式从 8 种扩展到 PSD 规范的 28 种 key（新增 `idiv` `lbrn` `dkCl` `div ` `lgCl`
  `sLit` `hLit` `vLit` `lLit` `pLit` `hMix` `smud` `fsub` `fdiv` `hue ` `sat ` `colr`
  `lum `），并修正原先把 `diss` 当作除法、把 `subtr`/`blend`/`add `/`excl` 当作规范 key 的映射错误。
- `diss`（Dissolve）是随机散布而非可分离公式，按 `norm` 近似并在文档标注。
- 分组按 `lsct` 树递归合成：`pass` 直通，其余先合成子树再按组级混合模式与不透明度混回父层；
  新增 `groupmul.psd`、`groupop.psd` 与对应像素测试，均与 psd-tools 逐像素一致。
- 识别图层样式、调整层、智能对象、文字、矢量蒙版等未渲染的附加信息块，
  以 warning 形式报告（`layer <name>: <feature> present but not rendered`），不再静默丢弃；
  新增 `effect.psd` 覆盖该路径。
- 测试 104 条，wasm-gc / js / native 三目标全绿。

## 0.3.1

- 修复 `composite` 对未被图层覆盖区域的背景：默认按文档是否带 alpha 通道选择透明/不透明黑，
  与 `composite_fast` 的合并图背景一致；CLI `--background` 改为显式 `RRGGBBAA`。
- 修复 16 位索引色样本生成器：`make_layer` 按 `channel_ids` 数量解包标量样本，新增
  `indexed16.psd` 及解析/光栅化/合成测试。
- 修复 wasm-gc 下错误输出重复写入 stdout 的问题：wasm 只写一次 stdout，js 同时写
  stdout 与 stderr（wasm-gc 后端不支持独立 stderr）。
- 测试 98 条；`tools/crosscheck.py` 覆盖 16 份样本（2 份 PSB 跳过，`outside.psd`
  的 psd-tools 合成背景不同而跳过合成对拍）。

## 0.3.0

格式核心补全与两处真实格式修正：

- PSB 图层矩形改为按 version 读取：PSB 用 8 字节有符号整数，PSD 保持 4 字节；新增 `read_i64_to_i32()` 与 `psb_rect.psb`（矩形 `8,16,40,48`）验证非零非对称坐标。
- 索引色调色板改为三个 256 字节平面（R/G/B）解释；长度不足 768 时补 0 并记 warning，不再越界 panic；新增 `indexed8.psd` 与调色板/像素测试。
- 支持 16 位深度：通道样本按大端 u16 读取后 `>> 8` 归一化到 RGBA8，ZIP-prediction 按 u16 样本还原；新增 `rgb16.psd`（compression 3）。
- 支持 CMYK：4 通道按 PSD 的反相存储还原为墨量，再以 `R = 255 - min(255, C + K)` 的朴素公式转 RGB，不做 ICC；新增 `cmyk8.psd`。
- `check_pixels` 放行 16 位与 CMYK；README 支持矩阵改为「支持 8/16 位、RGB/灰度/索引/CMYK；不支持 32 位、Lab、双色调、ICC」。
- 测试 96 条（wasm-gc / js 双目标）；`tools/crosscheck.py` 覆盖 14 份样本（2 份 PSB 由 psd-tools 跳过）。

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
