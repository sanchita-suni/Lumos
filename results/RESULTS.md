# Lumos results

All numbers are from `scripts/evaluate.py` (Ultralytics `val`, imgsz 320, conf 0.001, IoU 0.7).
The **test** split was evaluated once, with the final model, and was never used for any choice.

## Overall (PyTorch `best.pt`)

| split | images | precision | recall | mAP@0.5 | mAP@0.5:0.95 |
|---|---:|---:|---:|---:|---:|
| val | 1,204 | 0.620 | 0.575 | **0.580** | 0.451 |
| test | 3,181 | 0.624 | 0.574 | **0.577** | 0.422 |

## Per class

| class | val P | val R | val AP@0.5 | val AP@0.5:0.95 | test P | test R | test AP@0.5 | test AP@0.5:0.95 |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| person | 0.695 | 0.455 | 0.525 | 0.356 | 0.673 | 0.469 | 0.507 | 0.326 |
| bicycle | 0.789 | 0.625 | 0.696 | 0.507 | 0.788 | 0.706 | 0.761 | 0.550 |
| car | 0.745 | 0.547 | 0.633 | 0.496 | 0.617 | 0.501 | 0.529 | 0.368 |
| motorcycle | 0.682 | 0.768 | 0.726 | 0.559 | 0.798 | 0.759 | 0.773 | 0.570 |
| bus | 0.737 | 0.818 | 0.831 | 0.745 | 0.814 | 0.832 | 0.877 | 0.759 |
| truck | 0.707 | 0.806 | 0.793 | 0.660 | 0.735 | 0.839 | 0.844 | 0.693 |
| traffic light | 0.671 | 0.576 | 0.606 | 0.424 | 0.604 | 0.576 | 0.526 | 0.321 |
| traffic sign | 0.526 | 0.842 | 0.841 | 0.806 | 0.570 | 0.509 | 0.559 | 0.477 |
| street light | 0.565 | 0.195 | 0.255 | 0.136 | 0.626 | 0.256 | 0.307 | 0.168 |
| bench | 0.074 | 0.333 | 0.042 | 0.023 | 0.051 | 0.333 | 0.104 | 0.057 |
| chair | 0.491 | 0.406 | 0.378 | 0.249 | 0.515 | 0.473 | 0.450 | 0.288 |
| table | 0.655 | 0.363 | 0.440 | 0.285 | 0.568 | 0.359 | 0.404 | 0.248 |
| dog | 0.899 | 0.932 | 0.968 | 0.843 | 0.888 | 0.901 | 0.935 | 0.814 |
| stairs | 0.536 | 0.579 | 0.548 | 0.373 | 0.573 | 0.619 | 0.602 | 0.360 |
| door | 0.533 | 0.383 | 0.417 | 0.308 | 0.544 | 0.474 | 0.480 | 0.325 |

Best 3 classes on test (AP@0.5): dog (0.935), bus (0.877), truck (0.844).

Worst 3 classes on test (AP@0.5): bench (0.104), street light (0.307), table (0.404).

## Export and quantisation (val split)

| model | size (MB) | val mAP@0.5 | val mAP@0.5:0.95 | Δ mAP@0.5 vs FP32 |
|---|---:|---:|---:|---:|
| PyTorch FP32 (`best.pt`) | 22.49 | 0.580 | 0.451 | +0.000 |
| TFLite FP16 | 22.37 | 0.582 | 0.450 | +0.002 |
| TFLite INT8, dynamic range (weights only, no calibration) | 11.4 | 0.577 | 0.446 | -0.003 |
| TFLite INT8, full integer (val-calibrated), float I/O | 11.49 | 0.566 | 0.421 | -0.014 |
| TFLite INT8, full integer (val-calibrated), int8 I/O ✅ shipped | 11.49 | 0.567 | 0.421 | -0.013 |

INT8 calibration data: lumos-nav 300 val images (seed 0), letterboxed RGB /255.

Shipped as `assets/model.tflite`: **lumos_int8_full.tflite** (full INT8 (int8 input/output), val-calibrated; 11.5 MB vs 22.4 MB FP16 for -0.013 val mAP@0.5 vs PyTorch).
