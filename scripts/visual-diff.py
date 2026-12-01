#!/usr/bin/env python3
"""visual-diff — 像素 diff 判定：把「视频/截图发现问题」变成「会红的判决」

由来（2026-12-01 18:20）：陈景翀问「step5 支持原生视频理解 用它做自动化测试是不是更好」。
答案写在 docs/VISUAL-TEST.md：**视频理解只当发现器，不当判定器**——「模型说好」不可证伪。
但视频发现的问题要能变成判决，中间需要一个**会红的桥**：本脚本。

它在 VISUAL-TEST.md 的分工表里占这一格：
    像素颜色 / 对齐 / 间距   →   像素 diff（阈值可判）  →   ✅ 会红  →   ✅ 可进验收

用法：
    # 判定：当前截图 vs 基线，差异超阈值则 exit 1
    python3 scripts/visual-diff.py baseline.png current.png

    # 自定义：容差 8（每通道允许 ±8）、阈值 0.5%、输出 diff 图
    python3 scripts/visual-diff.py base.png cur.png --tolerance 8 --threshold 0.005 --out /tmp/diff.png

    # 只看「有没有变」（严格模式：容差 0、阈值 0）
    python3 scripts/visual-diff.py base.png cur.png --strict

    # 自测：造两张图，证明它在该红时会红
    python3 scripts/visual-diff.py --selftest

退出码：
    0 = 差异在阈值内（可验收的「没变」）
    1 = 超阈值（可验收的「变了」）
    2 = 参数/读图错误

依赖：PIL（已有 12.2.0）。不装新库。
"""
import argparse
import sys
import tempfile
from pathlib import Path

try:
    from PIL import Image, ImageChops
except ImportError:
    print("需要 PIL：python3 -m pip install pillow", file=sys.stderr)
    sys.exit(2)


def load(path):
    try:
        img = Image.open(path)
        return img.convert("RGB")
    except Exception as e:  # noqa: BLE001
        print(f"读图失败 {path}: {e}", file=sys.stderr)
        sys.exit(2)


def diff_images(base, cur, tolerance: int):
    """返回 (差异像素数, 总像素数, diff 图 | None)。

    容差的意义：抗锯齿、亚像素渲染、字体 hinting 会让「看起来一样」的两帧差几个色阶。
    容差 0 = 逐位严格相等；容差 N = 每通道允许 ±N 的变化不算差异。
    """
    if base.size != cur.size:
        return None  # 尺寸不同，单独处理

    if tolerance <= 0:
        delta = ImageChops.difference(base, cur)
        # 任一通道非零即算差异
        gray = delta.convert("L")
        mask = gray.point(lambda v: 255 if v > 0 else 0)
    else:
        # 逐通道比较，超过容差才算差异
        delta = ImageChops.difference(base, cur)
        r, g, b = delta.split()
        # 三个通道都 <= tolerance 的像素视为无差异
        def under(ch):
            return ch.point(lambda v: 255 if v <= tolerance else 0)
        ok_r, ok_g, ok_b = under(r), under(g), under(b)
        same = ImageChops.multiply(ImageChops.multiply(ok_r, ok_g), ok_b)
        mask = same.point(lambda v: 0 if v == 255 else 255)

    total = base.size[0] * base.size[1]
    changed = sum(1 for p in mask.getdata() if p > 0)
    return changed, total, mask


def make_diff_overlay(base, cur, mask):
    """把差异区标红叠在基线上，方便人眼看。"""
    overlay = base.copy()
    red = Image.new("RGB", base.size, (255, 0, 0))
    overlay.paste(red, (0, 0), mask)
    return overlay


def run(base_path, cur_path, tolerance, threshold, out_path, strict):
    if strict:
        tolerance, threshold = 0, 0.0
    base = load(base_path)
    cur = load(cur_path)

    if base.size != cur.size:
        print(f"✗ 尺寸不同：基线 {base.size[0]}×{base.size[1]} vs 当前 {cur.size[0]}×{cur.size[1]}")
        print("  尺寸变化本身就是回归（布局被撑开/压缩），判超阈值。")
        return 1

    result = diff_images(base, cur, tolerance)
    if result is None:
        return 1
    changed, total, mask = result
    ratio = changed / total if total else 0.0

    print(f"像素 diff：{changed} / {total} = {ratio * 100:.3f}%（阈值 {threshold * 100:.3f}%，容差 ±{tolerance}）")

    if out_path:
        overlay = make_diff_overlay(base, cur, mask)
        overlay.save(out_path)
        print(f"diff 图：{out_path}")

    if ratio > threshold:
        print(f"✗ 超阈值 → exit 1（这是可验收的「变了」）")
        return 1
    print(f"✓ 在阈值内 → exit 0")
    return 0


def selftest():
    """红绿两测：证明这个判决在该红时会红。"""
    print("visual-diff selftest")
    with tempfile.TemporaryDirectory() as d:
        d = Path(d)
        base = Image.new("RGB", (100, 100), (255, 255, 255))
        base.save(d / "base.png")

        # ① 绿：完全相同
        base.save(d / "same.png")
        code_green = run(str(d / "base.png"), str(d / "same.png"), 0, 0.0, None, False)

        # ② 红：改 10×10 = 100 像素（1%），阈值 0.5%
        changed = base.copy()
        for x in range(10):
            for y in range(10):
                changed.putpixel((x, y), (0, 0, 0))
        changed.save(d / "changed.png")
        code_red = run(str(d / "base.png"), str(d / "changed.png"), 0, 0.005, None, False)

        # ③ 红：尺寸不同（布局被撑开）
        bigger = Image.new("RGB", (120, 100), (255, 255, 255))
        bigger.save(d / "bigger.png")
        code_size = run(str(d / "base.png"), str(d / "bigger.png"), 0, 0.0, None, False)

        # ④ 容差生效：改 1 个色阶，容差 8 → 应在阈值内
        subtle = base.copy()
        subtle.putpixel((50, 50), (252, 252, 252))
        subtle.save(d / "subtle.png")
        code_tol = run(str(d / "base.png"), str(d / "subtle.png"), 8, 0.0, None, False)

    cases = [
        ("① 完全相同 → 绿", code_green == 0),
        ("② 改 1% 像素生效红", code_red == 1),
        ("③ 尺寸不同 → 红", code_size == 1),
        ("④ 色阶微差在容差内 → 绿", code_tol == 0),
    ]
    for name, ok in cases:
        print(f"  {name} {'✓' if ok else '✗'}")
    passed = sum(1 for _, ok in cases if ok)
    print(f"自测 {passed}/{len(cases)} {'通过' if passed == len(cases) else '失败：判据没有区分力'}")
    return 0 if passed == len(cases) else 1


def main():
    p = argparse.ArgumentParser(description="像素 diff 判定（视频发现 → 会红判决的桥）")
    p.add_argument("baseline", nargs="?", help="基线截图")
    p.add_argument("current", nargs="?", help="当前截图")
    p.add_argument("--tolerance", type=int, default=4, help="每通道容差（默认 4，抗锯齿）")
    p.add_argument("--threshold", type=float, default=0.002, help="差异像素占比阈值（默认 0.2%%）")
    p.add_argument("--out", help="输出 diff 叠加图")
    p.add_argument("--strict", action="store_true", help="严格模式：容差 0、阈值 0")
    p.add_argument("--selftest", action="store_true", help="红绿两测")
    args = p.parse_args()

    if args.selftest:
        return selftest()
    if not args.baseline or not args.current:
        p.error("需要 baseline 与 current 两张图（或 --selftest）")
    return run(args.baseline, args.current, args.tolerance, args.threshold, args.out, args.strict)


if __name__ == "__main__":
    sys.exit(main())
