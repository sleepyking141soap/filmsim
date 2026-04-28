#!/usr/bin/env python3
"""Export FPGA-friendly test vectors from the film simulation golden model.

The generated files are intended for Verilog/SystemVerilog testbenches:
- input_rgb.mem: one 24-bit RGB pixel per line, formatted as RRGGBB.
- expected_rgb.mem: golden output pixels with the same format.
- tone_curve_lut.mem: one 8-bit tone LUT entry per line.
- register_writes.mem: AXI-Lite address/value pairs, both 32-bit hex.
- registers.csv: readable register initialization table.
"""

from __future__ import annotations

import argparse
import csv
import json
import re
from pathlib import Path
from typing import Any

import numpy as np

from run_reference import (
    apply_style,
    build_vignette_mask,
    build_tone_curve,
    list_images,
    load_styles,
    read_rgb_image,
    save_rgb_image,
)


DEFAULT_OUTPUT_ROOT = Path("vectors/generated")
REGISTER_BASE_TONE_LUT = 0x0100


def sanitize_name(name: str) -> str:
    return re.sub(r"[^0-9A-Za-z_.-]+", "_", name).strip("_")


def resolve_image_path(image_arg: str | None, input_dir: Path) -> Path:
    if image_arg:
        image_path = Path(image_arg)
        if not image_path.is_absolute():
            candidate = input_dir / image_path
            image_path = candidate if candidate.exists() else image_path
        if not image_path.exists():
            raise FileNotFoundError(f"Image not found: {image_path}")
        return image_path

    images = list_images(input_dir)
    if not images:
        raise FileNotFoundError(f"No images found in {input_dir}")
    return images[0]


def parse_crop(crop: str | None, width: int, height: int) -> tuple[int, int, int, int]:
    if crop is None:
        return 0, 0, width, height

    match = re.fullmatch(r"(\d+)x(\d+)(?:\+(\d+)\+(\d+))?", crop)
    if not match:
        raise ValueError("Crop must use WxH or WxH+X+Y format, for example 64x64+0+0")

    crop_w = int(match.group(1))
    crop_h = int(match.group(2))
    x0 = int(match.group(3) or 0)
    y0 = int(match.group(4) or 0)

    if crop_w <= 0 or crop_h <= 0:
        raise ValueError("Crop width and height must be positive")
    if x0 < 0 or y0 < 0 or x0 + crop_w > width or y0 + crop_h > height:
        raise ValueError(
            f"Crop {crop} exceeds image bounds {width}x{height}"
        )

    return x0, y0, crop_w, crop_h


def write_rgb_mem(path: Path, rgb: np.ndarray) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    flat = rgb.reshape(-1, 3)
    with path.open("w", encoding="utf-8", newline="\n") as f:
        for r, g, b in flat:
            f.write(f"{int(r):02X}{int(g):02X}{int(b):02X}\n")


def write_u8_mem(path: Path, values: np.ndarray) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    with path.open("w", encoding="utf-8", newline="\n") as f:
        for value in values.reshape(-1):
            f.write(f"{int(value):02X}\n")


def write_u16_mem(path: Path, values: np.ndarray, hex_digits: int = 4) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    with path.open("w", encoding="utf-8", newline="\n") as f:
        for value in values.reshape(-1):
            f.write(f"{int(value):0{hex_digits}X}\n")


def write_tone_curve_coe(path: Path, values: np.ndarray) -> None:
    hex_values = [f"{int(v):02X}" for v in values.reshape(-1)]
    path.parent.mkdir(parents=True, exist_ok=True)
    with path.open("w", encoding="utf-8", newline="\n") as f:
        f.write("memory_initialization_radix=16;\n")
        f.write("memory_initialization_vector=\n")
        f.write(",\n".join(hex_values))
        f.write(";\n")


def u32(value: int) -> int:
    return value & 0xFFFFFFFF


def pack_lut_word(values: np.ndarray, start: int) -> int:
    # byte0 = LUT[start], byte1 = LUT[start + 1], little-endian byte packing.
    return (
        int(values[start])
        | (int(values[start + 1]) << 8)
        | (int(values[start + 2]) << 16)
        | (int(values[start + 3]) << 24)
    )


def build_register_table(
    style_name: str,
    style: dict[str, Any],
    width: int,
    height: int,
    tone_lut: np.ndarray,
) -> list[dict[str, str]]:
    rows: list[dict[str, str]] = []

    def add(addr: int, name: str, value: int, note: str = "") -> None:
        rows.append({
            "addr_hex": f"0x{addr:04X}",
            "name": name,
            "value_hex": f"0x{u32(value):08X}",
            "value_dec": str(int(value)),
            "note": note,
        })

    add(0x0008, "WIDTH", width, "active image width in pixels")
    add(0x000C, "HEIGHT", height, "active image height in pixels")
    add(0x0028, "STRIDE_BYTES", width * 3, "RGB888 packed input stride")
    add(0x002C, "STYLE_ID", stable_style_id(style_name), "deterministic software style id")

    for idx, channel in enumerate(("R", "G", "B")):
        add(0x0030 + idx * 4, f"RGB_GAIN_{channel}_Q8", int(style["rgb_gain_q8"][idx]), "Q8 gain")

    add(0x003C, "BRIGHTNESS", int(style["brightness"]), "signed integer offset")
    add(0x0040, "CONTRAST_Q8", int(style["contrast_q8"]), "Q8 contrast")
    add(0x0044, "SATURATION_Q8", int(style["saturation_q8"]), "Q8 saturation")
    add(0x0048, "MONOCHROME_Q8", int(style.get("monochrome_q8", 0)), "Q8 mono blend")
    add(0x004C, "GRAIN_STRENGTH", int(style.get("grain_strength", 0)), "signed noise multiplier")
    add(0x0050, "GRAIN_SHADOW_Q8", int(style.get("grain_shadow_q8", 0)), "Q8 dark-region grain gain")
    add(0x0054, "GRAIN_SEED", int(style.get("grain_seed", 1)), "deterministic grain seed")
    add(0x0058, "VIGNETTE_STRENGTH_Q8", int(style.get("vignette_strength_q8", 0)), "Q8 corner attenuation")

    matrix = style["color_matrix_q8"]
    for row in range(3):
        for col in range(3):
            addr = 0x0060 + (row * 3 + col) * 4
            add(addr, f"COLOR_M{row}{col}_Q8", int(matrix[row][col]), "signed Q8 matrix coeff")

    for i in range(0, 256, 4):
        add(
            REGISTER_BASE_TONE_LUT + i,
            f"TONE_LUT_{i:03d}_{i + 3:03d}",
            pack_lut_word(tone_lut, i),
            "packed four 8-bit entries: byte0 is the lowest index",
        )

    return rows


def stable_style_id(style_name: str) -> int:
    value = 0
    for char in style_name.encode("utf-8"):
        value = ((value * 131) + char) & 0xFFFFFFFF
    return value


def write_register_files(case_dir: Path, rows: list[dict[str, str]]) -> None:
    csv_path = case_dir / "registers.csv"
    with csv_path.open("w", encoding="utf-8", newline="") as f:
        writer = csv.DictWriter(f, fieldnames=["addr_hex", "name", "value_hex", "value_dec", "note"])
        writer.writeheader()
        writer.writerows(rows)

    # This format is convenient for a testbench driver:
    # each line contains AXI-Lite address and write data.
    with (case_dir / "register_writes.mem").open("w", encoding="utf-8", newline="\n") as f:
        for row in rows:
            addr = int(row["addr_hex"], 16)
            value = int(row["value_hex"], 16)
            f.write(f"{addr:08X} {value:08X}\n")

    with (case_dir / "register_values.mem").open("w", encoding="utf-8", newline="\n") as f:
        for row in rows:
            f.write(f"{row['value_hex'][2:]}\n")


def export_vectors(args: argparse.Namespace) -> Path:
    styles = load_styles(args.styles)
    if args.style not in styles:
        raise KeyError(f"Style '{args.style}' not found. Available styles: {', '.join(styles)}")

    image_path = resolve_image_path(args.image, args.input)
    image = read_rgb_image(image_path)
    source_height, source_width, _ = image.shape

    x0, y0, width, height = parse_crop(args.crop, source_width, source_height)
    cropped = image[y0:y0 + height, x0:x0 + width, :]

    style = styles[args.style]
    expected = apply_style(cropped, style)
    tone_lut = build_tone_curve(style["tone_curve_points"])
    vignette_mask = build_vignette_mask(height, width, int(style.get("vignette_strength_q8", 0)))

    case_name = args.case or f"{image_path.stem}__{args.style}__{width}x{height}_x{x0}_y{y0}"
    case_name = sanitize_name(case_name)
    case_dir = args.output_root / case_name
    case_dir.mkdir(parents=True, exist_ok=True)

    write_rgb_mem(case_dir / "input_rgb.mem", cropped)
    write_rgb_mem(case_dir / "expected_rgb.mem", expected)
    write_u8_mem(case_dir / "tone_curve_lut.mem", tone_lut)
    write_u16_mem(case_dir / "vignette_mask.mem", vignette_mask, hex_digits=3)
    write_tone_curve_coe(case_dir / "tone_curve_lut.coe", tone_lut)

    save_rgb_image(case_dir / "input_preview.png", cropped)
    save_rgb_image(case_dir / "expected_preview.png", expected)

    register_rows = build_register_table(args.style, style, width, height, tone_lut)
    write_register_files(case_dir, register_rows)

    metadata = {
        "case": case_name,
        "source_image": str(image_path),
        "style": args.style,
        "source_width": source_width,
        "source_height": source_height,
        "crop": {"x": x0, "y": y0, "width": width, "height": height},
        "pixel_format": "RGB888",
        "pixel_order": "row-major, left-to-right, top-to-bottom",
        "rgb_mem_format": "24-bit hex per line: RRGGBB",
        "q_format": "Q8, where 256 means 1.0",
        "files": {
            "input_rgb_mem": "input_rgb.mem",
            "expected_rgb_mem": "expected_rgb.mem",
            "tone_curve_lut_mem": "tone_curve_lut.mem",
            "tone_curve_lut_coe": "tone_curve_lut.coe",
            "vignette_mask_mem": "vignette_mask.mem",
            "registers_csv": "registers.csv",
            "register_writes_mem": "register_writes.mem",
            "register_values_mem": "register_values.mem",
            "input_preview": "input_preview.png",
            "expected_preview": "expected_preview.png",
        },
    }

    with (case_dir / "metadata.json").open("w", encoding="utf-8", newline="\n") as f:
        json.dump(metadata, f, indent=2, ensure_ascii=False)
        f.write("\n")

    with (case_dir / "style_params.json").open("w", encoding="utf-8", newline="\n") as f:
        json.dump(style, f, indent=2, ensure_ascii=False)
        f.write("\n")

    return case_dir


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(description="Export FPGA test vectors from the golden model.")
    parser.add_argument("--input", type=Path, default=Path("data/input"), help="Input image directory.")
    parser.add_argument("--image", type=str, default=None, help="Image path or image name under --input.")
    parser.add_argument("--style", type=str, default="classic_chrome", help="Style name in configs/film_styles.json.")
    parser.add_argument("--styles", type=Path, default=Path("configs/film_styles.json"), help="Style JSON path.")
    parser.add_argument("--crop", type=str, default="64x64+0+0", help="Crop as WxH or WxH+X+Y. Use --crop full for full frame.")
    parser.add_argument("--case", type=str, default=None, help="Output case directory name.")
    parser.add_argument("--output-root", type=Path, default=DEFAULT_OUTPUT_ROOT, help="Generated vector root.")

    args = parser.parse_args()
    if args.crop == "full":
        args.crop = None
    return args


def main() -> None:
    case_dir = export_vectors(parse_args())
    print(f"Exported FPGA test vector case: {case_dir}")
    print(f"Metadata: {case_dir / 'metadata.json'}")


if __name__ == "__main__":
    main()
