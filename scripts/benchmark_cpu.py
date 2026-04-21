#!/usr/bin/env python3
"""Repeatable CPU baseline timing for the film simulation golden model."""

from __future__ import annotations

import argparse
import csv
import statistics
import time
from pathlib import Path
from typing import Any

from run_reference import apply_style, list_images, load_styles, read_rgb_image


def benchmark(
    input_dir: Path,
    styles: dict[str, dict[str, Any]],
    repeat: int,
    warmup: int,
    report_path: Path,
) -> None:
    images = list_images(input_dir)
    if not images:
        raise FileNotFoundError(f"No images found in {input_dir}")

    rows: list[dict[str, Any]] = []

    for image_path in images:
        rgb = read_rgb_image(image_path)
        height, width, _ = rgb.shape
        megapixels = width * height / 1_000_000.0

        for style_name, style in styles.items():
            for _ in range(warmup):
                apply_style(rgb, style)

            samples: list[float] = []
            for _ in range(repeat):
                start = time.perf_counter()
                apply_style(rgb, style)
                samples.append((time.perf_counter() - start) * 1000.0)

            avg_ms = statistics.mean(samples)
            min_ms = min(samples)
            max_ms = max(samples)

            rows.append({
                "image": image_path.name,
                "style": style_name,
                "width": width,
                "height": height,
                "repeat": repeat,
                "avg_ms": f"{avg_ms:.3f}",
                "min_ms": f"{min_ms:.3f}",
                "max_ms": f"{max_ms:.3f}",
                "avg_mpix_per_s": f"{megapixels / (avg_ms / 1000.0):.3f}",
            })
            print(f"{image_path.name:24s} {style_name:18s} avg={avg_ms:8.3f} ms min={min_ms:8.3f} ms")

    report_path.parent.mkdir(parents=True, exist_ok=True)
    with report_path.open("w", newline="", encoding="utf-8") as f:
        writer = csv.DictWriter(f, fieldnames=list(rows[0].keys()))
        writer.writeheader()
        writer.writerows(rows)

    print(f"\nSaved CPU benchmark report to: {report_path}")


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(description="Benchmark the CPU golden model.")
    parser.add_argument("--input", type=Path, default=Path("data/input"), help="Input image directory.")
    parser.add_argument("--styles", type=Path, default=Path("configs/film_styles.json"), help="Style JSON file.")
    parser.add_argument("--report", type=Path, default=Path("reports/cpu_benchmark.csv"), help="CSV report path.")
    parser.add_argument("--repeat", type=int, default=10, help="Timed runs per image/style.")
    parser.add_argument("--warmup", type=int, default=2, help="Warmup runs per image/style.")
    return parser.parse_args()


def main() -> None:
    args = parse_args()
    styles = load_styles(args.styles)
    benchmark(args.input, styles, args.repeat, args.warmup, args.report)


if __name__ == "__main__":
    main()
