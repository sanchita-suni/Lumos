"""Create a golden fixture for the Dart decoder test from the real INT8 model.

Runs the shipped full-INT8 TFLite model on one lumos-nav val image, saves the
raw int8 output tensor, and records the detections that Ultralytics' own
post-processing (`non_max_suppression`, class-aware) produces from that
same tensor. test/yolo_golden_test.dart then checks that the Dart decoder
reproduces them.

Usage:
    python scripts/make_decoder_fixture.py [--model assets/model.tflite] [--image <val image id>]
"""
import argparse
import json
from pathlib import Path

import cv2
import numpy as np
import tensorflow as tf
import torch
from ultralytics.utils.nms import non_max_suppression

ROOT = Path(__file__).resolve().parents[1]
FIXTURES = ROOT / "test" / "fixtures"
CONF, IOU, MAX_DET = 0.40, 0.45, 30


def letterbox(img_bgr: np.ndarray, size: int):
    """Same geometry as lib/detection/letterbox.dart."""
    h, w = img_bgr.shape[:2]
    r = min(size / w, size / h)
    cw, ch = round(w * r), round(h * r)
    pad_x, pad_y = (size - cw) // 2, (size - ch) // 2
    out = np.full((size, size, 3), 114, dtype=np.uint8)
    out[pad_y:pad_y + ch, pad_x:pad_x + cw] = cv2.resize(img_bgr, (cw, ch), interpolation=cv2.INTER_LINEAR)
    return cv2.cvtColor(out, cv2.COLOR_BGR2RGB), r, pad_x, pad_y


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--model", type=Path, default=ROOT / "assets" / "model.tflite")
    ap.add_argument("--image", default=None, help="val image id; default: first val image with >= 4 detections of >= 2 classes")
    args = ap.parse_args()

    labels = [l.strip() for l in (ROOT / "assets" / "labelmap.txt").read_text().splitlines() if l.strip()]
    val_dir = ROOT / "datasets" / "lumos-nav" / "images" / "val"
    interp = tf.lite.Interpreter(model_path=str(args.model))
    interp.allocate_tensors()
    inp, out = interp.get_input_details()[0], interp.get_output_details()[0]
    size = int(inp["shape"][1])

    def run(img_path: Path):
        img = cv2.imread(str(img_path))
        h, w = img.shape[:2]
        rgb, r, pad_x, pad_y = letterbox(img, size)
        x = rgb.astype(np.float32) / 255.0
        if inp["dtype"] != np.float32:
            s, zp = inp["quantization"]
            x = np.clip(np.round(x / s) + zp, -128, 127).astype(inp["dtype"])
        interp.set_tensor(inp["index"], x[None])
        interp.invoke()
        raw = interp.get_tensor(out["index"]).copy()  # [1, 19, N]
        if out["dtype"] == np.float32:
            y, oscale, ozp = raw.astype(np.float32), 0.0, 0
        else:
            oscale, ozp = out["quantization"]
            y = (raw.astype(np.float32) - ozp) * oscale
        y[:, :4] *= size  # normalised xywh -> input pixels, as Ultralytics' AutoBackend does
        det = non_max_suppression(torch.from_numpy(y), CONF, IOU, max_det=MAX_DET)[0].numpy()
        expected = []
        for x1, y1, x2, y2, score, cls in det:
            def fx(v): return float(np.clip(((v - pad_x) / r) / w, 0, 1))
            def fy(v): return float(np.clip(((v - pad_y) / r) / h, 0, 1))
            expected.append({"label": labels[int(cls)], "score": float(score),
                             "left": fx(x1), "top": fy(y1), "right": fx(x2), "bottom": fy(y2)})
        return raw, oscale, ozp, w, h, expected

    if args.image:
        img_path = val_dir / f"{args.image}.jpg"
        raw, oscale, ozp, w, h, expected = run(img_path)
    else:
        # First val image (sorted by id) with >= 4 detections from >= 2 classes.
        for img_path in sorted(val_dir.glob("*.jpg")):
            raw, oscale, ozp, w, h, expected = run(img_path)
            if len(expected) >= 4 and len({e["label"] for e in expected}) >= 2:
                break

    FIXTURES.mkdir(parents=True, exist_ok=True)
    (FIXTURES / "yolo_golden_output.bin").write_bytes(raw.tobytes())
    meta = {
        "source": f"lumos-nav val image {img_path.stem} (Open Images, CC BY 2.0)",
        "model": args.model.name,
        "frame_width": w, "frame_height": h, "input_size": size,
        "output_shape": [int(v) for v in raw.shape],
        "output_dtype": np.dtype(out["dtype"]).name,
        "output_scale": float(oscale), "output_zero_point": int(ozp),
        "conf": CONF, "iou": IOU, "max_det": MAX_DET,
        "labels": labels,
        "expected": expected,
    }
    (FIXTURES / "yolo_golden.json").write_text(json.dumps(meta, indent=2))
    print(f"{img_path.stem}: {len(expected)} detections")
    for e in expected:
        print(f"  {e['label']:<14} {e['score']:.3f}  [{e['left']:.3f}, {e['top']:.3f}, {e['right']:.3f}, {e['bottom']:.3f}]")


if __name__ == "__main__":
    main()
