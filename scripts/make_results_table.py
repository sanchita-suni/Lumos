"""Build results/RESULTS.md from the JSON files written by evaluate.py,
export_tflite.py and dataset_stats.py.

Usage:
    python scripts/make_results_table.py
"""
import json
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
RES = ROOT / "results"

# Display name, metrics tag, size key in exports.json
VARIANTS = [
    ("PyTorch FP32 (`best.pt`)", "pt", "best.pt"),
    ("TFLite FP16", "fp16", "lumos_fp16.tflite"),
    ("TFLite INT8, dynamic range (weights only, no calibration)", "int8_dynamic", "lumos_int8_dynamic.tflite"),
    ("TFLite INT8, full integer (val-calibrated), float I/O", "int8", "lumos_int8.tflite"),
    ("TFLite INT8, full integer (val-calibrated), int8 I/O", "int8_full", "lumos_int8_full.tflite"),
]


def load(name: str):
    p = RES / name
    return json.loads(p.read_text()) if p.exists() else None


def f3(x) -> str:
    return "–" if x is None else f"{x:.3f}"


def main() -> None:
    val = load("metrics_pt_val.json")
    test = load("metrics_pt_test.json")
    exports = load("exports.json") or {"size_mb": {}}
    shipped = load("shipped.json") or {}
    stats = load("dataset_stats.json") or {}
    lines = ["# Lumos results", ""]
    lines += ["All numbers are from `scripts/evaluate.py` (Ultralytics `val`, imgsz 320, conf 0.001, IoU 0.7).",
              "The **test** split was evaluated once, with the final model, and was never used for any choice.", ""]

    lines += ["## Overall (PyTorch `best.pt`)", "",
              "| split | images | precision | recall | mAP@0.5 | mAP@0.5:0.95 |",
              "|---|---:|---:|---:|---:|---:|"]
    for name, m in (("val", val), ("test", test)):
        if m:
            o = m["overall"]
            n_img = (stats.get(name) or {}).get("images", "")
            lines.append(f"| {name} | {n_img:,} | {f3(o['precision'])} | {f3(o['recall'])} | "
                         f"**{f3(o['mAP50'])}** | {f3(o['mAP50_95'])} |")
    lines.append("")

    if val and test:
        lines += ["## Per class", "",
                  "| class | val P | val R | val AP@0.5 | val AP@0.5:0.95 | test P | test R | test AP@0.5 | test AP@0.5:0.95 |",
                  "|---|---:|---:|---:|---:|---:|---:|---:|---:|"]
        for cls in test["per_class"]:
            v = val["per_class"].get(cls, {})
            t = test["per_class"][cls]
            lines.append(f"| {cls} | {f3(v.get('precision'))} | {f3(v.get('recall'))} | {f3(v.get('mAP50'))} | "
                         f"{f3(v.get('mAP50_95'))} | {f3(t['precision'])} | {f3(t['recall'])} | "
                         f"{f3(t['mAP50'])} | {f3(t['mAP50_95'])} |")
        lines.append("")
        ranked = sorted(test["per_class"].items(), key=lambda kv: kv[1]["mAP50"], reverse=True)
        best = ", ".join(f"{k} ({v['mAP50']:.3f})" for k, v in ranked[:3])
        worst = ", ".join(f"{k} ({v['mAP50']:.3f})" for k, v in ranked[-3:][::-1])
        lines += [f"Best 3 classes on test (AP@0.5): {best}.", "",
                  f"Worst 3 classes on test (AP@0.5): {worst}.", ""]

    lines += ["## Export and quantisation (val split)", "",
              "| model | size (MB) | val mAP@0.5 | val mAP@0.5:0.95 | Δ mAP@0.5 vs FP32 |",
              "|---|---:|---:|---:|---:|"]
    base = val["overall"]["mAP50"] if val else None
    for label, tag, size_key in VARIANTS:
        m = load(f"metrics_{tag}_val.json")
        size = exports["size_mb"].get(size_key)
        if m is None and size is None:
            continue
        o = m["overall"] if m else {}
        delta = (f"{o['mAP50'] - base:+.3f}" if m and base is not None else "–")
        mark = " ✅ shipped" if shipped.get("file") == size_key else ""
        lines.append(f"| {label}{mark} | {size if size is not None else '–'} | {f3(o.get('mAP50'))} | "
                     f"{f3(o.get('mAP50_95'))} | {delta} |")
    lines.append("")
    if exports.get("calibration"):
        lines += [f"INT8 calibration data: lumos-nav {exports['calibration']}.", ""]
    if shipped:
        lines += [f"Shipped as `assets/model.tflite`: **{shipped.get('file')}** ({shipped.get('reason', '')}).", ""]

    out = RES / "RESULTS.md"
    out.write_text("\n".join(lines), encoding="utf-8")
    print(f"wrote {out}")


if __name__ == "__main__":
    main()
