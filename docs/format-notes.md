# PSD/PSB 格式实现备忘

记录格式实测结论，以及实现中与常见文档不一致、需要后续维护者知道的地方。

## R1：PSB 的 RLE 行字节计数宽度

结论：**PSB 用 4 字节无符号行计数，PSD 用 2 字节**。

依据：psd-tools 1.27 的 `psd_tools/compression/rle.py` 中 `encode_rle` / `decode_rle` 根据版本选择解包格式：

```python
("H", "I")[version - 1]
```

version=1（PSD）→ `H`（2 字节），version=2（PSB）→ `I`（4 字节）。本仓库 `src/channels.mbt` 的 `PSB_RLE_COUNT_BYTES = 4` 与之一致；`testdata/psb8.psb` 含 RLE 图层，MoonBit 侧解析通过。

## R2：`8B64` 附加图层信息长度字段

结论：**不是所有 `8B64` 块都用 8 字节长度**。psd-tools 的 `tagged_blocks.py` 用 `_length_format` 决定：

```python
("I", "Q")[version == 2 and key in _BIG_KEYS]
```

只有大块键（`USER_MASK`、`LAYER_16`、`LAYER_32`、`LAYER`、`SAVING_MERGED_TRANSPARENCY16/32`、`ALPHA`、`FILTER_MASK`、`LINKED_LAYER2/3`、`LINKED_LAYER_EXTERNAL`、`FILTER_EFFECTS` 等）在 PSB 里用 8 字节；`luni`、`lsct`、`lyid` 即使签名为 `8B64` 也是 4 字节。

实现采用**自动探测**：先按 4 字节读长度；若块尾恰好落在 extra 段边界或下一块签名（`8BIM`/`8B64`）处，按 4 字节处理；否则再读 4 字节拼成 64 位长度。`read_block_length(..., force_b64_qword)` 保留给单测强制 8 字节路径。`testdata/psb8.psb` 同时含 `8B64` + `lyid` + 4 字节长度，已实测通过。

## R3：`moonbitlang/x/fs` 的签名

实测（`moonbitlang/x@0.5.0`，wasm-gc 与 js 均可用）：

- `read_file_to_bytes(String) -> Bytes raise IOError`
- `write_bytes_to_file(String, Bytes) -> Unit raise IOError`
- `IOError` 是 `suberror { IOError(String) }`

注意 `moonbitlang/x@0.5.9` 的 fs 在 js 目标编译会缺 `io.UnexpectedEof` / `os_error.from_errno`，因此 `moon.mod` 固定在 `0.5.0`。

## R4：ZIP 压缩通道（compression 2/3）

- **compression = 2**：2 字节压缩字之后是一条完整 zlib 流（RFC 1950），解压输出即通道样本。
- **compression = 3**：同一条 zlib 流，解压后每行是**水平差分**（TIFF Predictor 2）：
  `raw[i] = (delta[i] + raw[i-1]) & 0xFF`，行首 `previous = 0`。
  **没有 PNG 的 filter 字节**，也不是 `None/Sub/Up/Average/Paeth` 五选一。
- 依据：psd-tools 1.27 `compression/__init__.py` 的 `decode_prediction()` 对 8 位执行
  `_delta_decode()`（`np.cumsum(rows, axis=1)`）；`zippred8.psd` 的通道 SHA-256 与
  psd-tools 解出的字节完全一致。
- Adler-32 不校验；输出长度由调用方按 `width × height × 样本宽度` 严格约束。

## R5：PSB 图层矩形是 8 字节整数

PSD（version=1）的图层记录用 4 字节有符号整数存 `top/left/bottom/right`；PSB（version=2）用 8 字节。此前解析器无条件读 4 字节，`psb8.psb` 的矩形恰好是 `(0,0,h,w)`，读错也看不出差异。现由 `read_rect_coord()` 按 version 分支，`psb_rect.psb` 用 `(8,16,40,48)` 的非对称矩形锁定该行为，`tools/gen_fixtures.py` 的 `layer_record()` 同步按 version 写 4/8 字节。

## R6：索引色调色板是三个平面

色彩模式段里的索引调色板不是 `RGBRGB…` 交错，而是先 256 字节 R、再 256 字节 G、再 256 字节 B。解析为 `palette[i] = (raw[i], raw[256+i], raw[512+i])`。长度不足 768 时补 0 并写 warning，不越界 panic；`indexed8.psd` 的 `palette[0]/[1]/[255]` 与光栅像素均有测试。

## R7：16 位与 CMYK

- 16 位通道样本按大端 u16 读取，`>> 8` 归一化到 RGBA8；ZIP-prediction 的差分按 u16 样本逐行还原，不是按字节。`rgb16.psd` 的图层与合并段都走 compression 3。
- PSD 的 CMYK 通道存储是**反相**的：0 表示满墨。解码时先 `C = 255 - stored`，再用 `R = 255 - min(255, C + K)`、`G/M` 同理转 RGB。这是纯数学转换，不应用 ICC；psd-tools/PIL 使用乘法 K 公式，因此 `cmyk8.psd` 的图层合成不做逐像素对拍，只对合并段字节做校验。
- 仍不支持 32 位、Lab、双色调与 ICC 色彩管理。

## `lsct` 分组语义与常见误读相反

常见文档写「`1/2` 开分组、`3` 结束」，但 Photoshop/psd-tools 的真实语义是 **`3` = 分组头（BOUNDING_SECTION_DIVIDER），`1/2` = 分组结束**。`testdata/layers3.psd` 采用真实语义以便与 psd-tools 对拍。

实现做了双约定兼容：扫描记录中第一个分节标记，若为 `3` 按真实语义（3 开、1/2 闭）；若为 `1/2` 按该误读约定。这样既能读真实文件，也能读按手册构造的文件。

## PSB 与 psd-tools 的验收边界

psd-tools 1.27 的 `psd/header.py` 只支持 32 位尺寸（`HII`），**完全不能读 PSB**。`tools/crosscheck.py` 对 `.psb` 打印 `SKIP`，因此 `psb8.psb` 的验收依据是：

1. 自造样本字段与 `expected.json` 一致；
2. MoonBit 自身解析/合成结果与样本生成器的参考结果一致。

不要把 psd-tools 当作 PSB 的交叉验证来源。

## 合并图像数据的通道平面顺序

PSD 的合并图像数据按**通道平面**存储（先整幅 R，再整幅 G…），不是逐像素交错。初版样本生成器写成交错，导致 psd-tools 预览像素全错；现已修正。图层记录**自底向上**排列，`composite_layers` 从数组第 0 项（最底层）向末尾累加。

该顺序已用真实文件验证：`2layers.psd`（psd-tools 仓库样本，101×55，记录为 `Фон` → `Слой`）的图层合成与文件自带合并图逐像素一致（`tools/verify_order.py` 输出 ratio=0.000000，最大通道差 1，属 8 位取整）。`1layer.psd` 同样 ratio=0。`layers3.psd` 等自造样本的记录顺序也已按自底向上重建。

合并图像段的解压与图层通道共用同一套解码：

- RAW：`channels × height` 个平面直接拼接；
- RLE：行数同样是 `channels × height`，PSD 用 2 字节、PSB 用 4 字节行计数；
- ZIP（2/3）：整段是一条 zlib 流，压缩 3 的差分还原按 `channels × height` 行、每行 `width` 字节进行，再按平面切分。

`flat.psd` 的合并段使用 compression 3，其通道 SHA-256 与 psd-tools 逐字节一致。

## 图层蒙版

蒙版块的结构是：4 字节长度、矩形（4×Int32）、default color、flags，随后可选 real mask 字段、参数与 4 字节对齐填充。flags 位含义：

| 位 | 含义 |
|---|---|
| 0 | 位置相对于图层 |
| 1 | 蒙版被禁用 |
| 2 | 反相 |
| 3 | 用户蒙版由其他数据渲染 |
| 4 | 参数生效 |

像素存放在通道 id = -2 中，尺寸取蒙版矩形而不是图层矩形。`PsdFile::mask_image(index)` 将其解为不透明灰度图，CLI 用 `layer --mask` 导出。`composite` 在铺图层像素时按画布坐标采样该通道，令 `alpha *= mask / 255`；flags bit2 置位时取 `255 - mask`，蒙版矩形外取 default color。图层矩形与蒙版矩形不一致时，只有交集内的图层像素会拿到蒙版采样值。

`masked.psd` 的蒙版通道使用 RLE 压缩，其字节哈希与 psd-tools `layer.mask.topil()` 一致。

## 实现取舍

| 外部约定 | 实际实现 | 原因 |
|---|---|---|
| `moon fmt --check --target wasm-gc` | `moon fmt --check` | 当前 moon 0.1.20261104 的 `fmt` 不接受 `--target`，会直接报参数错误 |
| `moon.pkg.json` | `moon.pkg`（DSL） | 当前工具链 0.1.20261104 使用新式包描述文件 |
| `encode_png(img)` | `encode_png(img) raise PsdError` | 宽度为 0 时必须能报错 |
| 外部直接构造 `PsdError` / `CompositeOptions` | 库内提供 `PsdError::bad_signature` 等构造器与 `CompositeOptions::make` | MoonBit 跨包不能构造 suberror 变体与 `pub struct` 字面量 |
| `channel bytes` 包含蒙版 | 蒙版通道 (-2) 按蒙版矩形单独解码，不混入图层 RGBA | 蒙版尺寸常与图层不同，混入图层解码会误报 `Truncated` |
| 缺 alpha 通道记 warning | 缺 alpha 默认 255，不记 warning | 属定义行为；缺 R/G/B 仍记 warning |

## 图层顺序与取整

- 层记录**自底向上**，合成从数组第 0 项向末尾累加。已用外部真实文件 `2layers.psd` 的合并图验证（ratio=0，最大通道差 1），并用 `testdata/rle8.psd` 的「regression: layer records composite bottom-up」测试锁定。
- 合成取整：本实现按 `(v*255).round()` 取整；psd-tools 用 float32 转 uint8 时截断，软边像素可能差 1。`tools/verify_order.py` 以通道容差 1 比较，`tools/crosscheck.py` 的样本颜色已避开半整数边界以保持逐字节可复现。

## 已知限制

- 支持 8/16 位、RGB/灰度/索引/CMYK；不支持 32 位、Lab、双色调、ICC 色彩管理。像素蒙版参与合成；矢量蒙版、蒙版密度与羽化参数不参与。
- CMYK 使用 `R = 255 - min(255, C + K)` 的朴素转换，不做 ICC 色彩管理；与 Photoshop/PIL 的乘法 K 结果可能有差异。
- 分组只影响 `depth` 与展示，不参与像素合成（Photoshop 的分组本身不改变像素结果）。
- 图层样式、调整层、智能对象、文字均不渲染。

## R5. 混合模式 key 与公式

PSD 的混合模式是 8BIM 里 4 字符的 key，权威清单（对照 psd-tools 1.27 的
`BlendMode` 枚举逐项核实）共 28 个：

```
pass  norm  diss  dark  mul   idiv  lbrn  dkCl  lite  scrn  div   lddg  lgCl  over
sLit  hLit  vLit  lLit  pLit  hMix  diff  smud  fsub  fdiv  hue   sat   colr  lum
```

早期实现只覆盖 `norm mul  scrn over dark lite diff lddg` 八种，并把 `pass`
以外的未知 key 一律回退 `norm`。补全过程中发现两处原实现本身的映射错误：

- `diss` 是 **Dissolve**，不是 Divide。它是随机散布，只在 alpha < 255 时与
  `norm` 有可见差异，无法用逐通道公式表达；本实现按 `norm` 近似并在 README 标注。
- 原先臆造的 `subtr` / `blend` / `add ` / `excl` 并不存在于规范中。对应语义的真实
  key 是 `fsub`（Subtract）、`idiv`（Color Burn）、`lddg`（Linear Dodge）、
  `smud`（Exclusion）。

分离型公式逐通道计算；`hue ` `sat ` `colr` `lum ` 是**非分离型**，必须整像素先转
HSL 再回 RGB，不能塞进逐通道函数。

## R6. 分组（Group）的合成语义

图层记录里 `section` 为 3 的是分组开启标记，1/2 是关闭标记。扁平化后只保留开启
标记，关闭标记被丢弃，因此分组边界必须用 `depth` 重建：某分组的子层是其后所有
`depth` 严格大于自身 `depth` 的连续记录。

合成规则：

- 组级 key 为 `pass`（穿透）时，子层直接合成到父画布上，组本身不隔离像素；
- 其余 key 先把子层合成进一张透明子画布，再把子画布按组级 key 与不透明度混回父层。

`groupmul.psd`（组级 `mul `）与 `groupop.psd`（组级 `norm` + 不透明度 128）均与
psd-tools `composite(ignore_preview=True)` 逐像素一致（容差 1）。

注意一处实现差异：分组开启标记与关闭标记都会带 key，真实 Photoshop 文件里两者相同；
若人为构造出不一致的样本，psd-tools 取关闭标记的值，本实现取开启标记的值。

## R7. 未渲染的附加信息块

以下附加信息块会被识别并以 warning 形式报告，不再静默丢弃：

| key | 语义 |
|---|---|
| `fxrp` `lmfx` `lrFX` `lfx2` | 图层样式（阴影、描边、斜面等） |
| `TySh` | 文字层 |
| `SoLd` `PlLd` `SoLE` | 智能对象 |
| `brit` `levl` `curv` `hue2` `blnc` `mixr` `grdm` `phfl` `expA` `vibA` `nvrt` `thrs` `post` `clrL` | 调整层 |
| `vmsk` `vsms` | 矢量蒙版 |
| `iOpa` | 填充不透明度 |
| `artb` `artd` | 画板 |

warning 形如 `layer <name>: text layer present but not rendered`。
