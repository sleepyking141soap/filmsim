#!/usr/bin/env python3
"""Compare FPGA/RTL output against golden RGB vectors."""

from __future__ import annotations

import argparse
import json
import math
from pathlib import Path
from typing import Any

import numpy as np
from PIL import Image


def load_metadata(path: Path) -> dict[str, Any]:
    with path.open("r", encoding="utf-8") as f:
        return json.load(f)


def read_rgb_mem(path: Path, width: int | None, height: int | None) -> np.ndarray:
    values: list[list[int]] = []
    with path.open("r", encoding="utf-8") as f:
        for line_number, raw_line in enumerate(f, start=1):
            line = raw_line.split("#", 1)[0].split("//", 1)[0].strip()
            if not line:
                continue
            token = line.split()[0]
            if token.lower().startswith("0x"):
                token = token[2:]
            if len(token) != 6:
                raise ValueError(f"{path}:{line_number}: expected RRGGBB hex, got '{token}'")
            value = int(token, 16)
            values.append([(value >> 16) & 0xFF, (value >> 8) & 0xFF, value & 0xFF])

    array = np.array(values, dtype=np.uint8)
    if width is not None and height is not None:
        expected_pixels = width * height
        if array.shape[0] != expected_pixels:
            raise ValueError(
                f"{path}: expected {expected_pixels} pixels from metadata, got {array.shape[0]}"
            )
        return array.reshape(height, width, 3)
    return array.reshape(-1, 3)


def read_rgb_image(path: Path) -> np.ndarray:
    with Image.open(path) as img:
        return np.array(img.convert("RGB"), dtype=np.uint8)


def read_rgb_source(path: Path, width: int | None, height: int | None) -> np.ndarray:
    if path.suffix.lower() in {".png", ".jpg", ".jpeg", ".bmp", ".tif", ".tiff"}:
        return read_rgb_image(path)
    return read_rgb_mem(path, width, height)


def psnr_from_mse(mse: float) -> float:
    if mse == 0:
        return math.inf
    return 20.0 * math.log10(255.0 / math.sqrt(mse))


def write_diff_image(path: Path, diff: np.ndarray) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    # Amplify small differences so off-by-one errors are visible.
    visual = np.clip(diff.astype(np.int32) * 16, 0, 255).astype(np.uint8)
    Image.fromarray(visual, mode="RGB").save(path)


def compare(args: argparse.Namespace) -> dict[str, Any]:
    metadata: dict[str, Any] | None = load_metadata(args.metadata) if args.metadata else None
    width = args.width
    height = args.height

    if metadata:
        crop = metadata["crop"]
        width = width or int(crop["width"])
        height = height or int(crop["height"])

    expected_path = args.expected
    if expected_path is None:
        if metadata is None:
            raise ValueError("Provide --expected or --metadata")
        expected_path = args.metadata.parent / metadata["files"]["expected_rgb_mem"]

    actual_path = args.actual
    if actual_path is None:
        raise ValueError("Provide --actual")

    expected = read_rgb_source(expected_path, width, height).astype(np.int16)
    actual = read_rgb_source(actual_path, width, height).astype(np.int16)

    if expected.shape != actual.shape:
        raise ValueError(f"Shape mismatch: expected {expected.shape}, actual {actual.shape}")

    signed_delta = expected.astype(np.int32) - actual.astype(np.int32)
    diff = np.abs(signed_delta).astype(np.uint8)
    mse = float(np.mean(signed_delta ** 2))
    max_per_channel = np.max(diff.reshape(-1, 3), axis=0)

    result = {
        "expected": str(expected_path),
        "actual": str(actual_path),
        "shape": list(expected.shape),
        "tolerance": int(args.tolerance),
        "pass": bool(int(np.max(diff)) <= args.tolerance),
        "max_abs_error": int(np.max(diff)),
        "mean_abs_error": float(np.mean(diff)),
        "mse": mse,
        "psnr_db": "inf" if math.isinf(psnr_from_mse(mse)) else round(psnr_from_mse(mse), 4),
        "max_error_r": int(max_per_channel[0]),
        "max_error_g": int(max_per_channel[1]),
        "max_error_b": int(max_per_channel[2]),
    }

    if args.diff_image:
        write_diff_image(args.diff_image, diff)
        result["diff_image"] = str(args.diff_image)

    if args.report:
        args.report.parent.mkdir(parents=True, exist_ok=True)
        with args.report.open("w", encoding="utf-8", newline="\n") as f:
            json.dump(result, f, indent=2)
            f.write("\n")

    return result


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(description="Compare RTL output against golden RGB vectors.")
    parser.add_argument("--metadata", type=Path, default=None, help="metadata.json from export_test_vectors.py.")
    parser.add_argument("--expected", type=Path, default=None, help="Expected RGB .mem or image path.")
    parser.add_argument("--actual", type=Path, required=True, help="Actual RGB .mem or image path.")
    parser.add_argument("--width", type=int, default=None, help="Image width, required without metadata for .mem files.")
    parser.add_argument("--height", type=int, default=None, help="Image height, required without metadata for .mem files.")
    parser.add_argument("--tolerance", type=int, default=1, help="Allowed max absolute per-channel error.")
    parser.add_argument("--report", type=Path, default=Path("reports/compare_output.json"), help="JSON report path.")
    parser.add_argument("--diff-image", type=Path, default=None, help="Optional amplified RGB diff image output.")
    return parser.parse_args()


def main() -> None:
    result = compare(parse_args())
    status = "PASS" if result["pass"] else "FAIL"
    print(f"{status}: max_abs_error={result['max_abs_error']} mean_abs_error={result['mean_abs_error']:.6f} psnr={result['psnr_db']}")


if __name__ == "__main__":
    main()
