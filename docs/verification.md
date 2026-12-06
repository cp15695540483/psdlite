# 验证记录

本文件记录发布前在本机（Windows 11，moon 0.1.20261104）实际执行的验证结果。
所有命令均在仓库根目录执行，可直接复现。

## 环境

```
moon 0.1.20261104 (940aa18 2026-11-04)
preferred_target = wasm-gc
```

## 门禁命令

| 命令 | 结果 |
|---|---|
| `moon fmt --check` | exit 0 |
| `moon check --target wasm-gc --deny-warn` | exit 0，0 警告 |
| `moon build --target wasm-gc` | exit 0 |
| `moon test --target wasm-gc` | **96 passed, 0 failed** |
| `moon test --target js` | **96 passed, 0 failed** |

## CLI 实测

```
$ moon run cmd/main --target wasm-gc -- info testdata/rgb8.psd --verbose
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

```
$ moon run cmd/main --target wasm-gc -- info testdata/rgb16.psd
version=1
width=12
height=6
depth=16
color_mode=RGB
channels=3
```

```
$ moon run cmd/main --target wasm-gc -- layers testdata/psb_rect.psb
index=0 depth=0 name="Offset" id=1 rect=(8,16,40,48) blend=norm opacity=255 visible=true clipping=0
```

```
$ moon run cmd/main --target wasm-gc -- layers testdata/layers3.psd
index=0 depth=0 name="Base" id=1 rect=(0,0,32,32) blend=diss opacity=255 visible=true clipping=0
index=1 depth=0 name="Group A" id=2 rect=(0,0,0,0) blend=pass opacity=255 visible=true clipping=0
index=2 depth=1 name="Inner" id=3 rect=(8,8,24,24) blend=norm opacity=128 visible=false clipping=0
```

错误路径（退出码 1）：

```
$ moon run cmd/main --target wasm-gc -- info README.md
error=BadSignature: # ps
```

`layer --mask` 对 `testdata/masked.psd` 的第 0 层导出成功（退出码 0）；对无蒙版层报
`InvalidValue: layer has no mask`，退出码 1。

## 示例

```
$ moon run examples --target wasm-gc
canvas=32x32
layers=3
- Base id=1 rect=(0,0,32,32) blend=diss opacity=255 visible=true
- Group A id=2 rect=(0,0,0,0) blend=pass opacity=255 visible=true
- Inner id=3 rect=(8,8,24,24) blend=norm opacity=128 visible=false
wrote read_layers.png (32x32)
```

## 样本与交叉核对

```
$ python tools/gen_fixtures.py
$ git diff --exit-code testdata        # exit 0，样本可确定性复现
$ python tools/crosscheck.py
all samples matched                    # 14 份样本；psd-tools 跳过 psb8.psb、psb_rect.psb
  note: composite skipped for cmyk8.psd (psd-tools/PIL uses multiplicative K, this build uses C+K)
$ python tools/compare_layers.py
all layer stacks matched
```

- `rgb16.psd` 的图层与合并段均为 compression 3（16 位 ZIP-prediction），
  与 psd-tools 解出的合并图像逐字节一致。
- `indexed8.psd` 的调色板按 R/G/B 三个平面写入，`palette[0]/[1]/[255]` 与
  `testdata/expected.json` 的 `palette_samples` 一致，光栅像素为
  `(0,255,0)`、`(1,254,3)`、`(255,0,253)`。
- `cmyk8.psd` 的合并段按 `R = 255 - min(255, C + K)` 校验通过。图层合成不做
  psd-tools 对拍：PIL 使用乘法 K 公式，与本项目指定的加法公式不同，差异已记录。

`tools/verify_order.py` 对每个含合并图的仓库样本逐一验证，全部 `ratio=0`：

| 样本 | 差异像素 / 总数 | max_delta |
|---|---|---|
| `blend.psd` | 0 / 256 | 1 |
| `cmyk8.psd` | 0 / 80 | 0 |
| `flat.psd` | 0 / 240 | 0 |
| `indexed8.psd` | 0 / 32 | 0 |
| `layers3.psd` | 0 / 1024 | 0 |
| `masked.psd` | 0 / 120 | 0 |
| `psb8.psb` | 0 / 64 | 1 |
| `psb_rect.psb` | 0 / 3584 | 0 |
| `rgb8.psd` | 0 / 3072 | 0 |
| `rgb16.psd` | 0 / 72 | 0 |
| `rle8.psd` | 0 / 3072 | 0 |
| `unknown_res.psd` | 0 / 256 | 0 |
| `zipchannel.psd` | 0 / 64 | 0 |
| `zippred8.psd` | 0 / 192 | 0 |

外部真实样本（本机 `E:/p的项目/_samples`，不在仓库内）：

```
$ python tools/verify_order.py E:/p的项目/_samples/2layers.psd
size=101x55
differing_pixels=0 total=5555 ratio=0.000000 max_delta=1
order consistent with the merged image

$ python tools/verify_order.py E:/p的项目/_samples/1layer.psd
size=101x55
differing_pixels=0 total=5555 ratio=0.000000 max_delta=0
order consistent with the merged image
```

`max_delta=1` 是 8 位取整差异：本实现 `round()`，Photoshop/psd-tools 的浮点管线转
uint8 时截断。工具以通道容差 1 判定，详见 `docs/format-notes.md`。

## 发布预演

```
$ moon publish --dry-run
Check passed
validating packaged zip: _build/publish/cp15695540483-psdlite-0.3.0.zip
running moon check on extracted package
Check passed
Server status: 403 Forbidden, detail: User mismatch:
The username in the module config file (cp15695540483) does not match
the authenticated user's username (LL728).
```

打包与解包后的本地 `moon check` 均通过；但当前 mooncakes 登录账号是 `LL728`，
与模块 owner `cp15695540483` 不一致，注册表拒绝发布。**0.3.0 尚未发布**，需用
`cp15695540483` 账号重新 `moon login` 后再执行 `moon publish`。

## 已知限制

- `moon test --target native` 需要 MSVC Build Tools，本机无法执行，
  以 CI 的 native job 结果为准。
- 支持 8/16 位、RGB/灰度/索引/CMYK；不支持 32 位、Lab、双色调与 ICC 色彩管理。
- CMYK 使用 `R = 255 - min(255, C + K)` 的纯数学转换，与 Photoshop/PIL 的乘法 K
  结果可能有差异。
- 图层蒙版可解析、可导出，但不参与 `composite` 的像素合成。

## 日期

2026-12-06
