# 验证记录

本文件记录本项目在发布前于本机（Windows, moon 0.1.20261104）实际执行的验证结果。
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
| `moon check --target wasm-gc --deny-warn` | exit 0，无警告 |
| `moon build --target wasm-gc` | exit 0，产出 `cmd/main.wasm` 与 `examples.wasm` |
| `moon test --target wasm-gc` | **76 passed, 0 failed** |
| `moon test --target js` | **76 passed, 0 failed** |

```
test-wasm-gc: Total tests: 76, passed: 76, failed: 0.
test-js:      Total tests: 76, passed: 76, failed: 0.
```

## CLI 实测

### info

```
$ moon run cmd/main --target wasm-gc -- info testdata/rgb8.psd
version=1
width=64
height=48
depth=8
color_mode=RGB
channels=3
```

### layers

```
$ moon run cmd/main --target wasm-gc -- layers testdata/layers3.psd
index=0 depth=0 name="Group A" id=2 rect=(0,0,0,0) blend=pass opacity=255 visible=true clipping=0
index=1 depth=1 name="Inner" id=3 rect=(8,8,24,24) blend=norm opacity=128 visible=false clipping=0
index=2 depth=0 name="Base" id=1 rect=(0,0,32,32) blend=diss opacity=255 visible=true clipping=0
```

### composite

```
$ moon run cmd/main --target wasm-gc -- composite testdata/blend.psd -o verify_blend.png
$ python tools/dump_png.py verify_blend.png
width=16
height=16
```

### 错误路径

```
$ moon run cmd/main --target wasm-gc -- composite testdata/zipchannel.psd -o /tmp/x.png
error=UnsupportedFeature: zip channel
EXIT=1
```

## 测试样本

`tools/gen_fixtures.py` 生成的样本重跑后 `testdata/expected.json` 内容稳定（确定性）。
5 份可合成样本的 PNG 原始像素 SHA-256 与 `expected.json` 中的 `composite_sha256` 一致，
由 `src/psd_test.mbt` 内联断言保证。

## 已知限制

- `moon test --target native` 需要 MSVC Build Tools，该结果以 CI 为准。
- 与 `psd-tools` 的独立交叉核对在本机无法执行（安装环境受限），CI 的 `fixtures` job 会跑。
- 16/32 位深度、CMYK/Lab 等色彩模式、ZIP 压缩通道不在支持范围内，见 README 的 Non-goals。

## 日期

2026-12-03
