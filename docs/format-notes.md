# PSD/PSB 格式实现备忘

记录手册第 5 节 R1–R3 的实测结论，以及实现中与手册文字不一致、需要后续维护者知道的地方。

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

## `lsct` 分组语义与手册相反

手册 F5 写「`1/2` 开分组、`3` 结束」，但 Photoshop/psd-tools 的真实语义是 **`3` = 分组头（BOUNDING_SECTION_DIVIDER），`1/2` = 分组结束**。`testdata/layers3.psd` 采用真实语义以便与 psd-tools 对拍。

实现做了双约定兼容：扫描记录中第一个分节标记，若为 `3` 按真实语义（3 开、1/2 闭）；若为 `1/2` 按手册语义。这样既能读真实文件，也能读按手册构造的文件。

## PSB 与 psd-tools 的验收边界

psd-tools 1.27 的 `psd/header.py` 只支持 32 位尺寸（`HII`），**完全不能读 PSB**。`tools/crosscheck.py` 对 `.psb` 打印 `SKIP`，因此 `psb8.psb` 的验收依据是：

1. 自造样本字段与 `expected.json` 一致；
2. MoonBit 自身解析/合成结果与样本生成器的参考结果一致。

不要把 psd-tools 当作 PSB 的交叉验证来源。

## 合并图像数据的通道平面顺序

PSD 的合并图像数据按**通道平面**存储（先整幅 R，再整幅 G…），不是逐像素交错。初版样本生成器写成交错，导致 psd-tools 预览像素全错；现已修正。图层记录顺序为 top-down，合成从数组末尾（最底层）向上叠。

## 与手册的必要适配

| 手册 | 实际实现 | 原因 |
|---|---|---|
| `moon fmt --check --target wasm-gc` | `moon fmt --check` | 当前 moon 0.1.20261104 的 `fmt` 不接受 `--target`，会直接报参数错误 |
| `moon.pkg.json` | `moon.pkg`（DSL） | 当前工具链 0.1.20261104 使用新式包描述文件 |
| `encode_png(img)` | `encode_png(img) raise PsdError` | T9 要求宽度为 0 时报错，必须能抛错 |
| 外部直接构造 `PsdError` / `CompositeOptions` | 库内提供 `PsdError::bad_signature` 等构造器与 `CompositeOptions::make` | MoonBit 跨包不能构造 suberror 变体与 `pub struct` 字面量 |
| `channel bytes` 包含蒙版 | 跳过 channel id < -1 的蒙版通道 | 蒙版尺寸可与图层不同，强行解码会误报 `Truncated`；蒙版不在 v1 范围内 |
| 缺 alpha 通道记 warning | 缺 alpha 默认 255，不记 warning | 属定义行为；缺 R/G/B 仍记 warning |

## 已知限制

- 只支持 8 位、RGB/灰度/索引色；ZIP 压缩通道报 `UnsupportedFeature("zip channel")`。
- 分组只影响 `depth` 与展示，不参与像素合成（Photoshop 的分组本身不改变像素结果）。
- 图层样式、蒙版、调整层、智能对象、文字均不渲染。
- 图层顺序假设：层记录自顶向下，合成从数组末尾向前累加。**该假设未经真实 Photoshop 文件验证**——所有测试样本由 tools/gen_fixtures.py 以同样的顺序假设生成，因此单元测试无法证伪。若拿到真实文件，应先核对这一点。
