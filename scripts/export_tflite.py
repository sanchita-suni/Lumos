"""Export the trained Lumos detector to TFLite (FP16 and INT8) at 320x320.

Usage:
    python scripts/export_tflite.py [--weights runs/lumos-nav/weights/best.pt] [--calib-images 300]

Steps
1. FP16: Ultralytics `export(format="tflite", half=True)` (PyTorch -> ONNX ->
   TF SavedModel via onnx2tf -> TFLite). This also leaves the SavedModel.
2. INT8: the SavedModel from step 1 is quantised with TensorFlow's
   TFLiteConverter, using a representative dataset of lumos-nav **val** images
   preprocessed exactly as at inference (RGB, letterbox to 320 with grey 114
   padding, scaled to [0, 1]). Weights are quantised per channel.
   (Ultralytics' own `int8=True` path calls onnx2tf's calibration, which fails
   with onnx2tf 1.19 / TF 2.15; calling the converter directly also gives
   per-channel instead of per-tensor weights.)

Outputs in exports/:
    lumos_fp16.tflite          FP16 weights, float32 I/O
    lumos_int8_dynamic.tflite  INT8 weights only (dynamic range), no calibration
    lumos_int8.tflite          full INT8 (weights + activations), float32 I/O
    lumos_int8_full.tflite     full INT8 including int8 input / output tensors

The test split is never touched here. Sizes go to results/exports.json.
"""
import argparse
import json
import random
import shutil
import zipfile
from pathlib import Path

import cv2
import numpy as np
from ultralytics import YOLO

ROOT = Path(__file__).resolve().parents[1]
DATA_DIR = ROOT / "datasets" / "lumos-nav"
DEFAULT_OUT = ROOT / "exports"


def letterbox(img_bgr: np.ndarray, size: int) -> np.ndarray:
    """Resize keeping aspect ratio and pad to size x size with 114 (Ultralytics style). Returns RGB."""
    h, w = img_bgr.shape[:2]
    r = min(size / h, size / w)
    nh, nw = round(h * r), round(w * r)
    resized = cv2.resize(img_bgr, (nw, nh), interpolation=cv2.INTER_LINEAR)
    out = np.full((size, size, 3), 114, dtype=np.uint8)
    top, left = (size - nh) // 2, (size - nw) // 2
    out[top:top + nh, left:left + nw] = resized
    return cv2.cvtColor(out, cv2.COLOR_BGR2RGB)


def representative_dataset(images: list[Path], size: int):
    def gen():
        for p in images:
            img = cv2.imread(str(p))
            if img is None:
                continue
            x = letterbox(img, size).astype(np.float32) / 255.0
            yield [x[None]]
    return gen


def build_metadata(weights: Path, imgsz: int) -> str:
    """Ultralytics-style metadata so `YOLO("x.tflite").val()` knows names, stride and size."""
    model = YOLO(str(weights))
    return json.dumps({
        "description": "Lumos YOLOv8s fine-tuned on lumos-nav (15 classes)",
        "author": "Sanchita Sunil",
        "task": "detect",
        "stride": int(max(model.model.stride)),
        "batch": 1,
        "imgsz": [imgsz, imgsz],
        "names": {int(k): v for k, v in model.names.items()},
    }, indent=2)


def has_metadata(tflite: Path) -> bool:
    try:
        with zipfile.ZipFile(tflite) as zf:
            return "metadata.json" in zf.namelist()
    except zipfile.BadZipFile:
        return False


def add_metadata(tflite: Path, metadata: str) -> None:
    """Append metadata.json the way Ultralytics does (the TFLite runtime ignores trailing bytes)."""
    if not has_metadata(tflite):
        with zipfile.ZipFile(tflite, "a", zipfile.ZIP_DEFLATED) as zf:
            zf.writestr("metadata.json", metadata)


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--weights", type=Path, default=ROOT / "runs/lumos-nav/weights/best.pt")
    ap.add_argument("--imgsz", type=int, default=320)
    ap.add_argument("--calib-images", type=int, default=300, help="number of val images for INT8 calibration")
    ap.add_argument("--out", type=Path, default=DEFAULT_OUT)
    ap.add_argument("--skip-fp16", action="store_true", help="reuse an existing *_saved_model")
    args = ap.parse_args()

    out = args.out.resolve()
    out.mkdir(parents=True, exist_ok=True)
    weights = (args.weights if args.weights.is_absolute() else ROOT / args.weights).resolve()
    saved_model = weights.with_name(weights.stem + "_saved_model")
    fp16_src = saved_model / f"{weights.stem}_float16.tflite"

    # 1. FP16 (and the SavedModel) via Ultralytics
    if not args.skip_fp16:
        print("== FP16 export (Ultralytics) ==")
        YOLO(str(weights)).export(format="tflite", imgsz=args.imgsz, half=True)
    metadata = build_metadata(weights, args.imgsz)
    shutil.copy2(fp16_src, out / "lumos_fp16.tflite")
    add_metadata(out / "lumos_fp16.tflite", metadata)

    # 2. INT8 via TFLiteConverter, calibrated on val images
    import tensorflow as tf

    val_images = sorted((DATA_DIR / "images" / "val").glob("*.jpg"))
    random.Random(0).shuffle(val_images)
    calib = val_images[: args.calib_images]
    print(f"== INT8 export: calibrating on {len(calib)} lumos-nav val images ==")

    def converter():
        c = tf.lite.TFLiteConverter.from_saved_model(str(saved_model))
        c.optimizations = [tf.lite.Optimize.DEFAULT]
        return c

    variants = {}

    c = converter()  # weights-only INT8, no calibration
    variants["lumos_int8_dynamic.tflite"] = c.convert()

    c = converter()
    c.representative_dataset = representative_dataset(calib, args.imgsz)
    c.target_spec.supported_ops = [tf.lite.OpsSet.TFLITE_BUILTINS_INT8]
    variants["lumos_int8.tflite"] = c.convert()  # float32 I/O, int8 inside

    c = converter()
    c.representative_dataset = representative_dataset(calib, args.imgsz)
    c.target_spec.supported_ops = [tf.lite.OpsSet.TFLITE_BUILTINS_INT8]
    c.inference_input_type = tf.int8
    c.inference_output_type = tf.int8
    variants["lumos_int8_full.tflite"] = c.convert()

    for name, blob in variants.items():
        path = out / name
        path.write_bytes(blob)
        add_metadata(path, metadata)

    for name in ["lumos_fp16.tflite", *variants]:
        interp = tf.lite.Interpreter(model_path=str(out / name))
        i, o = interp.get_input_details()[0], interp.get_output_details()[0]
        print(f"  {name:28s} {(out / name).stat().st_size / 1e6:6.2f} MB  "
              f"in {i['shape']} {i['dtype'].__name__} q={i['quantization']}  "
              f"out {o['shape']} {o['dtype'].__name__} q={o['quantization']}")

    sizes = {p.name: round(p.stat().st_size / 1e6, 2) for p in sorted(out.glob("lumos_*.tflite"))}
    sizes["best.pt"] = round(weights.stat().st_size / 1e6, 2)
    dest = (ROOT / "results" if out == DEFAULT_OUT else out) / "exports.json"
    dest.parent.mkdir(exist_ok=True)
    dest.write_text(json.dumps({
        "imgsz": args.imgsz,
        "calibration": f"{len(calib)} val images (seed 0), letterboxed RGB /255",
        "size_mb": sizes,
    }, indent=2))
    print(json.dumps(sizes, indent=2))


if __name__ == "__main__":
    main()
