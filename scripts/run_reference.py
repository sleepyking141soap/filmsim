#!/usr/bin/env python3
"""PC-side golden model for the FPGA/NPU film simulation project.

The implementation intentionally uses FPGA-friendly operations:
Q8 fixed-point gains, 3x3 color matrix multiplication, 1D LUT tone curves,
coordinate-hash grain, and a precomputable vignette mask.
"""

from __future__ import annotations

import argparse
import csv
import json
import time
from pathlib import Path
from typing import Any

import numpy as np
from PIL import Image


IMAGE_EXTENSIONS = {".jpg", ".jpeg", ".png", ".bmp", ".tif", ".tiff"}


def clip_u8(array: np.ndarray) -> np.ndarray:
    return np.clip(array, 0, 255).astype(np.uint8)


def q8_mul(value: np.ndarray, coeff: np.ndarray | int) -> np.ndarray:
    return ((value.astype(np.int32) * coeff + 128) >> 8).astype(np.int32)


def load_styles(path: Path) -> dict[str, dict[str, Any]]:
    with path.open("r", encoding="utf-8") as f:
        styles = json.load(f)
    if not styles:
        raise ValueError(f"No styles found in {path}")
    return styles


def list_images(input_dir: Path) -> list[Path]:
    return sorted(
        p for p in input_dir.iterdir()
        if p.is_file() and p.suffix.lower() in IMAGE_EXTENSIONS
    )


def build_tone_curve(points: list[list[int]]) -> np.ndarray:
    if len(points) < 2:
        raise ValueError("tone_curve_points must contain at least two points")

    xp = np.array([p[0] for p in points], dtype=np.float32)
    fp = np.array([p[1] for p in points], dtype=np.float32)

    if xp[0] != 0 or xp[-1] != 255:
        raise ValueError("tone_curve_points must start at x=0 and end at x=255")
    if np.any(np.diff(xp) <= 0):
        raise ValueError("tone_curve_points x values must be strictly increasing")

    lut = np.interp(np.arange(256, dtype=np.float32), xp, fp)
    return clip_u8(np.rint(lut))


def apply_rgb_gain(rgb: np.ndarray, gain_q8: list[int]) -> np.ndarray:
    gain = np.array(gain_q8, dtype=np.int32).reshape(1, 1, 3)
    return q8_mul(rgb, gain)


def apply_color_matrix(rgb: np.ndarray, matrix_q8: list[list[int]]) -> np.ndarray:
    matrix = np.array(matrix_q8, dtype=np.int32)
    src = rgb.astype(np.int32)

    r = src[:, :, 0]
    g = src[:, :, 1]
    b = src[:, :, 2]

    out_r = (matrix[0, 0] * r + matrix[0, 1] * g + matrix[0, 2] * b + 128) >> 8
    out_g = (matrix[1, 0] * r + matrix[1, 1] * g + matrix[1, 2] * b + 128) >> 8
    out_b = (matrix[2, 0] * r + matrix[2, 1] * g + matrix[2, 2] * b + 128) >> 8

    return np.stack([out_r, out_g, out_b], axis=2).astype(np.int32)


def apply_contrast_brightness(rgb: np.ndarray, contrast_q8: int, brightness: int) -> np.ndarray:
    centered = rgb.astype(np.int32) - 128
    return (((centered * contrast_q8 + 128) >> 8) + 128 + brightness).astype(np.int32)


def luminance_q8(rgb: np.ndarray) -> np.ndarray:
    src = rgb.astype(np.int32)
    return ((77 * src[:, :, 0] + 150 * src[:, :, 1] + 29 * src[:, :, 2] + 128) >> 8).astype(np.int32)


def apply_saturation_and_mono(rgb: np.ndarray, saturation_q8: int, monochrome_q8: int) -> np.ndarray:
    y = luminance_q8(rgb)
    y3 = y[:, :, None]

    saturated = y3 + (((rgb.astype(np.int32) - y3) * saturation_q8 + 128) >> 8)
    if monochrome_q8 <= 0:
        return saturated.astype(np.int32)

    mono = np.repeat(y3, 3, axis=2)
    return ((mono * monochrome_q8 + saturated * (256 - monochrome_q8) + 128) >> 8).astype(np.int32)


def apply_tone_curve(rgb: np.ndarray, lut: np.ndarray) -> np.ndarray:
    clipped = clip_u8(rgb)
    return lut[clipped].astype(np.int32)


def coordinate_noise(height: int, width: int, seed: int) -> np.ndarray:
    """Deterministic 8-bit coordinate hash, easy to replace by LFSR in FPGA."""
    y = np.arange(height, dtype=np.uint32).reshape(height, 1)
    x = np.arange(width, dtype=np.uint32).reshape(1, width)
    n = x * np.uint32(1103515245) + y * np.uint32(12345) + np.uint32(seed)
    n ^= n >> np.uint32(16)
    n *= np.uint32(2246822519)
    n ^= n >> np.uint32(13)
    return (n & np.uint32(255)).astype(np.int32) - 128


def apply_grain(rgb: np.ndarray, strength: int, shadow_q8: int, seed: int) -> np.ndarray:
    if strength <= 0:
        return rgb.astype(np.int32)

    height, width, _ = rgb.shape
    y = luminance_q8(rgb)
    noise = coordinate_noise(height, width, seed)

    # Grain is stronger in darker regions, which resembles film response.
    shadow = np.maximum(0, 160 - y)
    weight_q8 = 256 + ((shadow * shadow_q8 + 128) >> 8)
    # noise is Q7-ish [-128, 127], so strength remains a pixel-level amplitude.
    scaled = noise * strength * weight_q8
    delta = np.where(
        scaled >= 0,
        (scaled + (1 << 14)) >> 15,
        -(((-scaled) + (1 << 14)) >> 15),
    ).astype(np.int32)

    return rgb.astype(np.int32) + delta[:, :, None]


def build_vignette_mask(height: int, width: int, strength_q8: int) -> np.ndarray:
    if strength_q8 <= 0:
        return np.full((height, width), 256, dtype=np.int32)

    yy = np.linspace(-1.0, 1.0, height, dtype=np.float32).reshape(height, 1)
    xx = np.linspace(-1.0, 1.0, width, dtype=np.float32).reshape(1, width)
    radius2 = np.clip(xx * xx + yy * yy, 0.0, 1.25)
    attenuation = 1.0 - (strength_q8 / 256.0) * radius2
    return np.rint(np.clip(attenuation, 0.0, 1.0) * 256.0).astype(np.int32)


def apply_vignette(rgb: np.ndarray, strength_q8: int) -> np.ndarray:
    height, width, _ = rgb.shape
    mask_q8 = build_vignette_mask(height, width, strength_q8)
    return q8_mul(rgb, mask_q8[:, :, None])


def apply_style(rgb_u8: np.ndarray, style: dict[str, Any]) -> np.ndarray:
    rgb = rgb_u8.astype(np.int32)

    rgb = apply_rgb_gain(rgb, style["rgb_gain_q8"])
    rgb = apply_color_matrix(rgb, style["color_matrix_q8"])
    rgb = apply_contrast_brightness(rgb, style["contrast_q8"], style["brightness"])
    rgb = apply_saturation_and_mono(rgb, style["saturation_q8"], style.get("monochrome_q8", 0))

    tone_lut = build_tone_curve(style["tone_curve_points"])
    rgb = apply_tone_curve(rgb, tone_lut)

    rgb = apply_grain(
        rgb,
        int(style.get("grain_strength", 0)),
        int(style.get("grain_shadow_q8", 0)),
        int(style.get("grain_seed", 1)),
    )
    rgb = apply_vignette(rgb, int(style.get("vignette_strength_q8", 0)))

    return clip_u8(rgb)


def read_rgb_image(path: Path) -> np.ndarray:
    with Image.open(path) as img:
        return np.array(img.convert("RGB"), dtype=np.uint8)


def save_rgb_image(path: Path, rgb: np.ndarray) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    Image.fromarray(rgb, mode="RGB").save(path)


def create_sample_image(output_path: Path, width: int = 960, height: int = 540) -> None:
    output_path.parent.mkdir(parents=True, exist_ok=True)

    x = np.linspace(0, 255, width, dtype=np.float32).reshape(1, width)
    y = np.linspace(0, 255, height, dtype=np.float32).reshape(height, 1)

    r = np.tile(x, (height, 1))
    g = np.tile(y, (1, width))
    b = 128 + 70 * np.sin(np.linspace(0, 6 * np.pi, width, dtype=np.float32)).reshape(1, width)
    b = np.tile(b, (height, 1))

    img = np.stack([r, g, b], axis=2)

    # Add several color patches and a bright area to make style differences visible.
    patches = [
        (40, 60, [220, 60, 45]),
        (180, 60, [40, 170, 80]),
        (320, 60, [50, 100, 230]),
        (460, 60, [240, 210, 60]),
        (600, 60, [210, 80, 200]),
    ]
    for px, py, color in patches:
        img[py:py + 90, px:px + 110, :] = color

    yy, xx = np.ogrid[:height, :width]
    circle = (xx - int(width * 0.72)) ** 2 + (yy - int(height * 0.56)) ** 2 < int(height * 0.18) ** 2
    img[circle] = [245, 235, 210]

    save_rgb_image(output_path, clip_u8(img))


def process_images(
    input_dir: Path,
    output_dir: Path,
    styles: dict[str, dict[str, Any]],
    report_path: Path,
) -> None:
    images = list_images(input_dir)
    if not images:
        raise FileNotFoundError(
            f"No images found in {input_dir}. Put test images there or run with --create-sample."
        )

    report_path.parent.mkdir(parents=True, exist_ok=True)
    rows: list[dict[str, Any]] = []

    for image_path in images:
        rgb = read_rgb_image(image_path)
        height, width, _ = rgb.shape

        for style_name, style in styles.items():
            start = time.perf_counter()
            result = apply_style(rgb, style)
            elapsed_ms = (time.perf_counter() - start) * 1000.0

            out_name = f"{image_path.stem}__{style_name}.png"
            save_rgb_image(output_dir / style_name / out_name, result)

            megapixels = width * height / 1_000_000.0
            rows.append({
                "image": image_path.name,
                "style": style_name,
                "width": width,
                "height": height,
                "megapixels": f"{megapixels:.3f}",
                "elapsed_ms": f"{elapsed_ms:.3f}",
                "mpix_per_s": f"{megapixels / (elapsed_ms / 1000.0):.3f}",
            })
            print(f"{image_path.name:24s} {style_name:18s} {elapsed_ms:8.3f} ms")

    with report_path.open("w", newline="", encoding="utf-8") as f:
        writer = csv.DictWriter(f, fieldnames=list(rows[0].keys()))
        writer.writeheader()
        writer.writerows(rows)

    print(f"\nSaved reference outputs to: {output_dir}")
    print(f"Saved timing report to:    {report_path}")


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(description="Run the PC-side film simulation golden model.")
    parser.add_argument("--input", type=Path, default=Path("data/input"), help="Input image directory.")
    parser.add_argument("--output", type=Path, default=Path("data/output_ref"), help="Output directory.")
    parser.add_argument("--styles", type=Path, default=Path("configs/film_styles.json"), help="Style JSON file.")
    parser.add_argument("--report", type=Path, default=Path("reports/baseline.csv"), help="CSV timing report path.")
    parser.add_argument("--create-sample", action="store_true", help="Create a synthetic sample image in the input directory.")
    return parser.parse_args()


def main() -> None:
    args = parse_args()

    if args.create_sample:
        sample_path = args.input / "sample_color_chart.png"
        create_sample_image(sample_path)
        print(f"Created sample image: {sample_path}")

    styles = load_styles(args.styles)
    process_images(args.input, args.output, styles, args.report)


if __name__ == "__main__":
    main()
