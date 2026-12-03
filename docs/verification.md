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
| `moon test --target wasm-gc` | **77 passed, 0 failed** |
| `moon test --target js` | **77 passed, 0 failed** |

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
```

错误路径（均退出码 1）：

```
$ ... composite testdata/zipchannel.psd -o /tmp/z.png
error=UnsupportedFeature: zip channel

$ ... info README.md
error=BadSignature: # ps
```

## 示例

```
$ moon run examples --target wasm-gc
canvas=32x32
layers=3
- Group A id=2 rect=(0,0,0,0) blend=pass opacity=255 visible=true
- Inner id=3 rect=(8,8,24,24) blend=norm opacity=128 visible=false
- Base id=1 rect=(0,0,32,32) blend=diss opacity=255 visible=true
wrote read_layers.png (32x32)
```

## 本次修复

- `README.md` 的 `--verbose` 示例从 `icc_bytes=88 / resources=3`
  改为与实际一致的 `icc_bytes=0 / resources=2`。
- `PsdFile::composite` 现在会在存在合并 alpha 通道时写入一条 warning，
  不再静默忽略该标志。
- 新增回归测试「merged alpha is reported instead of silently ignored」，
  测试总数从 76 增至 77。
- `.gitignore` 忽略示例产物 `read_layers.png`。

## 已知限制

- `moon test --target native` 需要 MSVC Build Tools，本机无法执行，
  以 CI 的 native job 结果为准。
- 16/32 位深度、CMYK/Lab 色彩模式、ZIP 压缩通道不在支持范围内，
  见 README 的 Non-goals 段。
- 图层堆叠顺序假设（记录自顶向下）尚未用真实 Photoshop 文件交叉验证；
  全部测试样本由同一生成器产出，无法自证该假设。

## 日期

2026-12-05

