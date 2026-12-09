"""Evaluate a Lumos model on the val and/or test split and save the metrics.

Usage:
    python scripts/evaluate.py --weights runs/lumos-nav/weights/best.pt --splits val test
    python scripts/evaluate.py --weights exports/lumos_int8.tflite --splits val --tag int8

Writes results/metrics_<tag>_<split>.json (overall + per-class precision,
recall, mAP@0.5 and mAP@0.5:0.95).

The test split is for the final reported number only: thresholds and model
choices are made on val.
"""
import argparse
import json
import platform
from datetime import datetime, timezone
from pathlib import Path

from ultralytics import YOLO

ROOT = Path(__file__).resolve().parents[1]
DATA = ROOT / "datasets" / "lumos-nav" / "lumos-nav.yaml"
RESULTS = ROOT / "results"


def evaluate(weights: Path, split: str, tag: str, imgsz: int, batch: int, device: str | None,
             results_dir: Path = RESULTS) -> dict:
    model = YOLO(str(weights), task="detect")
    is_tflite = weights.suffix == ".tflite"
    metrics = model.val(
        data=str(DATA),
        split=split,
        imgsz=imgsz,
        batch=1 if is_tflite else batch,
        conf=0.001,
        iou=0.7,
        device=device or ("cpu" if is_tflite else None),
        plots=True,
        project=str(ROOT / "runs" / "eval") if results_dir == RESULTS else str(results_dir / "runs"),
        name=f"{tag}_{split}",
        exist_ok=True,
        verbose=True,
    )
    box = metrics.box
    names = metrics.names
    per_class = {}
    for i, c in enumerate(box.ap_class_index):
        per_class[names[int(c)]] = {
            "precision": float(box.p[i]),
            "recall": float(box.r[i]),
            "mAP50": float(box.ap50[i]),
            "mAP50_95": float(box.ap[i]),
        }
    result = {
        "weights": str(weights.relative_to(ROOT)) if weights.is_relative_to(ROOT) else str(weights),
        "tag": tag,
        "split": split,
        "imgsz": imgsz,
        "images": int(metrics.seen) if hasattr(metrics, "seen") else None,
        "overall": {
            "precision": float(box.mp),
            "recall": float(box.mr),
            "mAP50": float(box.map50),
            "mAP50_95": float(box.map),
        },
        "per_class": per_class,
        "speed_ms_per_image": {k: float(v) for k, v in metrics.speed.items()},
        "evaluated_at": datetime.now(timezone.utc).isoformat(timespec="seconds"),
        "host": platform.platform(),
    }
    results_dir.mkdir(parents=True, exist_ok=True)
    out = results_dir / f"metrics_{tag}_{split}.json"
    out.write_text(json.dumps(result, indent=2))
    o = result["overall"]
    print(f"[{tag}/{split}] P={o['precision']:.3f} R={o['recall']:.3f} "
          f"mAP50={o['mAP50']:.3f} mAP50-95={o['mAP50_95']:.3f} -> {out}")
    return result


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--weights", type=Path, default=ROOT / "runs/lumos-nav/weights/best.pt")
    ap.add_argument("--splits", nargs="+", default=["val", "test"], choices=["val", "test"])
    ap.add_argument("--tag", default="pt")
    ap.add_argument("--imgsz", type=int, default=320)
    ap.add_argument("--batch", type=int, default=32)
    ap.add_argument("--device", default=None)
    ap.add_argument("--results-dir", type=Path, default=RESULTS)
    args = ap.parse_args()
    weights = args.weights if args.weights.is_absolute() else (ROOT / args.weights)
    for split in args.splits:
        evaluate(weights.resolve(), split, args.tag, args.imgsz, args.batch, args.device, args.results_dir)


if __name__ == "__main__":
    main()
