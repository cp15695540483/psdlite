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
| `moon test --target wasm-gc` | **89 passed, 0 failed** |
| `moon test --target js` | **89 passed, 0 failed** |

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
all samples matched                    # 10 份样本；psd-tools 跳过 psb8.psb
$ python tools/compare_layers.py
all layer stacks matched
```

`tools/verify_order.py` 用合并图像自证图层顺序（本机保留外部真实样本，不在仓库内）：

```
$ python tools/verify_order.py E:/p的项目/_samples/2layers.psd
size=101x55
differing_pixels=0 total=5555 ratio=0.000000 max_delta=1
order consistent with the merged image

$ python tools/verify_order.py E:/p的项目/_samples/1layer.psd
size=101x55
differing_pixels=0 total=5555 ratio=0.000000 max_delta=0
order consistent with the merged image

$ python tools/verify_order.py testdata/flat.psd
size=20x12
differing_pixels=0 total=240 ratio=0.000000 max_delta=0
order consistent with the merged image
```

`max_delta=1` 是 8 位取整差异：本实现 `round()`，Photoshop/psd-tools 的浮点管线转
uint8 时截断。工具以通道容差 1 判定，详见 `docs/format-notes.md`。

## 发布预演

```
$ moon publish --dry-run
Check passed
validating packaged zip: _build/publish/cp15695540483-psdlite-0.2.0.zip
running moon check on extracted package
Check passed
Server status: 403 Forbidden, detail: User mismatch:
The username in the module config file (cp15695540483) does not match
the authenticated user's username (qqq66668).
```

打包与解包后的本地 `moon check` 均通过；但当前 mooncakes 登录账号是 `qqq66668`，
与模块 owner `cp15695540483` 不一致，注册表拒绝发布。**0.2.0 尚未发布**，需用
`cp15695540483` 账号重新 `moon login` 后再执行 `moon publish`。

## 已知限制

- `moon test --target native` 需要 MSVC Build Tools，本机无法执行，
  以 CI 的 native job 结果为准。
- 16/32 位深度、CMYK/Lab 色彩模式不在支持范围内，见 README 的 Non-goals 段。
- 图层蒙版可解析、可导出，但不参与 `composite` 的像素合成。

## 日期

2026-12-05
