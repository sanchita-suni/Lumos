# Lumos: on-device obstacle alerts for visually impaired pedestrians

**Author:** Sanchita Sunil

Lumos is an Android app (Flutter) that watches the path ahead through the phone camera and speaks short alerts such as *"car ahead, left"* or *"stairs close, ahead"*. Detection runs fully on the phone with a YOLOv8s model I fine-tuned on 15 street and indoor obstacle classes and quantised to INT8 TFLite. There is no network connection, no account and no API key.

<!-- Demo GIF: record a short walk with the debug overlay on, save as docs/demo.gif, then replace the line below with:
<p align="center"><img src="docs/demo.gif" alt="Demo: Lumos announcing obstacles while walking" width="300"></p>
-->
> 🎬 **Demo GIF:** _coming soon_

<!-- Screenshots: save to docs/ and replace the placeholder row with:
| ![Navigating](docs/screenshot_navigation.png) | ![Debug overlay](docs/screenshot_debug.png) | ![TalkBack](docs/screenshot_talkback.png) |
-->
| Navigating | Debug overlay (FPS / latency) | TalkBack |
|---|---|---|
| _screenshot coming soon_ | _screenshot coming soon_ | _screenshot coming soon_ |

---

## 1. Problem

People with low or no vision rely on a white cane or a guide dog. Both are excellent at what is directly in front of the feet but say little about what is a few metres ahead: an approaching bicycle, a parked car across the pavement, a flight of stairs, or the door you are looking for. Commercial assistive apps exist, but many send camera frames to a server, which adds latency, costs data and fails without signal.

Lumos's goal is a **private, offline, low-latency** "second pair of eyes" that runs on an ordinary mid-range Android phone and only speaks when it matters.

## 2. How it works

```mermaid
flowchart LR
    subgraph UI["UI isolate"]
        CAM["CameraService<br/>startImageStream<br/>YUV420 480p"] -->|"one frame in flight;<br/>drop while busy"| DS["DetectorService<br/>(SendPort)"]
        DS -->|"detections + timings"| AS["AlertService<br/>AlertPolicy"]
        AS --> TTS["flutter_tts<br/>en-IN"]
        AS --> VIB["Vibration<br/>(close obstacles)"]
        DS --> OVL["Debug overlay<br/>FPS / latency"]
    end
    subgraph W["Detector isolate"]
        PRE["YUV→RGB + rotate<br/>+ letterbox 320×320"] --> Q["quantise<br/>(uint8 LUT → int8)"]
        Q --> TFL["TFLite / LiteRT<br/>YOLOv8s INT8"]
        TFL --> DQ["dequantise<br/>[1, 19, 2100]"]
        DQ --> DEC["decode boxes<br/>conf ≥ 0.40"]
        DEC --> NMS["per-class NMS<br/>IoU 0.45"]
    end
    DS -.->|"frame planes"| PRE
    NMS -.->|"boxes in frame coords"| DS
```

**Per frame:**

1. **Camera.** `CameraController.startImageStream` delivers 480p YUV420 frames. `CameraService` keeps at most one frame in flight and drops new frames while the detector is busy, so latency never piles up.
2. **Preprocess** (detector isolate). One nearest-neighbour pass converts YUV420 to RGB (BT.601), rotates by the sensor orientation so "left" really means left, and letterboxes to 320×320 with grey (114) padding, matching the Ultralytics training pipeline.
3. **Inference.** The model runs on a long-lived background isolate that owns the interpreter (`tflite_flutter` / LiteRT, 4 CPU threads). The INT8 model's input is quantised through a 256-entry lookup table built from the tensor's scale and zero point.
4. **Decode.** The YOLOv8 head emits `[1, 4 + 15, 2100]`: box centre, width and height (normalised to the input) plus 15 sigmoid class scores per anchor, with no objectness score. The decoder dequantises, keeps anchors whose best class score is ≥ 0.40, runs **per-class** NMS (IoU 0.45), and maps boxes back through the letterbox to normalised frame coordinates.
5. **Alert policy.** For each class, Lumos takes the most urgent box and computes:
   - **direction** from the box centre x: `left` (< 0.35) / `ahead` / `right` (> 0.65);
   - **close** when the box is taller than 45% of the frame (with higher bars for classes that are always tall, such as doors, stairs and street lights);
   - **urgency** = priority tier (vehicles, stairs and doors first) + closeness + being straight ahead + size.

   An object must appear in 2 consecutive processed frames (which filters flicker) and each class has a 5 s cooldown. A class that *becomes* close can re-alert after 1.5 s. Close obstacles also trigger a 150 ms vibration. Lumos speaks only when the TTS engine is idle, so alerts never queue up and go stale.

**Code layout**

```
lib/
  main.dart                     app entry, portrait lock, high-contrast theme
  config.dart                   thresholds and timings (tuned on val only)
  detection/                    pure Dart, unit tested
    preprocess.dart             YUV420/BGRA → RGB, rotation, letterbox
    letterbox.dart              letterbox geometry and inverse mapping
    tensor_codec.dart           float / int8 / uint8 input encoding, output dequantisation
    yolo_decoder.dart           YOLOv8 output decoding + per-class NMS
    detection.dart              Detection / DetectionResult
  alerts/alert_policy.dart      direction, closeness, priority, cooldown (pure Dart, unit tested)
  services/
    camera_service.dart         camera + frame dropping
    detector_service.dart       background isolate that owns the interpreter
    alert_service.dart          TTS + vibration on top of AlertPolicy
    perf_monitor.dart           FPS / latency moving averages
  screens/navigation_screen.dart
  widgets/                      start/stop control, debug overlay
scripts/                        dataset stats, evaluation, TFLite export (Python)
results/                        metrics JSON / tables produced by the scripts
```

## 3. Dataset: `lumos-nav`

| | images | source |
|---|---:|---|
| train | 28,344 | Open Images V7 *train* |
| val | 1,204 | Open Images V7 *validation* |
| test | 3,181 | Open Images V7 *test* |

**Where the images come from.** Every image is from [Open Images Dataset V7](https://storage.googleapis.com/openimages/web/index.html) (Google). I checked this by matching image IDs against the official bounding-box CSVs: each lumos-nav split is drawn only from the corresponding official Open Images split, so the test images were never seen during training or model selection.

**Classes (15)** and how they map from Open Images labels. Boxes flagged `IsGroupOf` (one box around a crowd) are dropped.

| id | class | Open Images label(s) | train | val | test |
|---:|---|---|---:|---:|---:|
| 0 | person | Person, Man, Woman, Boy, Girl | 35,299 | 1,186 | 3,226 |
| 1 | bicycle | Bicycle | 5,441 | 248 | 633 |
| 2 | car | Car | 10,090 | 444 | 1,008 |
| 3 | motorcycle | Motorcycle | 4,751 | 117 | 631 |
| 4 | bus | Bus | 4,247 | 66 | 375 |
| 5 | truck | Truck | 3,711 | 189 | 476 |
| 6 | traffic light | Traffic light | 7,411 | 33 | 165 |
| 7 | traffic sign | Traffic sign, Stop sign | 5,171 | 19 | 198 |
| 8 | street light | Street light | 10,100 | 41 | 354 |
| 9 | bench | Bench | 4,850 | 6 | 15 |
| 10 | chair | Chair | 13,443 | 433 | 1,200 |
| 11 | table | Table | 5,153 | 383 | 724 |
| 12 | dog | Dog | 3,484 | 278 | 487 |
| 13 | stairs | Stairs | 3,031 | 28 | 139 |
| 14 | door | Door | 3,765 | 154 | 585 |
| | **total boxes** | | **119,947** | **3,625** | **10,216** |

The val split is small for some classes (bench 6, traffic sign 19, stairs 28, traffic light 33 instances), so per-class val AP for those is noisy. The test split has more of each and is the number I report.

**Licences.** Open Images annotations are released by Google LLC under [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/). The images are listed as having a [CC BY 2.0](https://creativecommons.org/licenses/by/2.0/) licence (they come from Flickr), but Google notes it has not verified each image's licence. The dataset itself is **not** redistributed in this repository. The detector was initialised from Ultralytics' COCO-pretrained `yolov8s.pt` ([AGPL-3.0](https://github.com/ultralytics/ultralytics/blob/main/LICENSE)).

*Not used:* an earlier experiment downloaded BDD100K (driving scenes), but none of its images are in lumos-nav.

## 4. Training setup

| | |
|---|---|
| Model | YOLOv8s (11.1 M params), initialised from COCO `yolov8s.pt` |
| Input | 320 × 320 (chosen for phone latency) |
| Epochs | 60 (cosine LR, patience 15); mosaic off for the last 10 |
| Optimiser | SGD, lr0 0.01, momentum 0.9, weight decay 5e-4, batch 48, AMP |
| Augmentation | Ultralytics defaults: mosaic, HSV, translate 0.1, scale 0.5, horizontal flip 0.5 |
| Hardware | NVIDIA RTX 3050 Laptop GPU (6 GB) |
| Framework | Ultralytics 8.3.194, PyTorch 2.5.1 + CUDA 12.1 |

Training ran in three sessions (resumed from `last.pt` at epochs 38 and 46). Model selection (best epoch) and every threshold in `lib/config.dart` used the **val** split only.

```bash
# train (or resume)
yolo detect train model=yolov8s.pt data=datasets/lumos-nav/lumos-nav.yaml imgsz=320 epochs=60 batch=48 cos_lr=True patience=15 name=lumos-nav
yolo detect train resume model=runs/lumos-nav/weights/last.pt
```

Training curves: [`runs/lumos-nav/results.png`](runs/lumos-nav/results.png).

## 5. Results

All numbers come from [`scripts/evaluate.py`](scripts/evaluate.py) (Ultralytics `val`, imgsz 320). Raw JSON is in [`results/`](results/) and the full tables are in [`results/RESULTS.md`](results/RESULTS.md). **The test split was evaluated once, on the final model, and was never used to choose anything.**

### Overall (PyTorch `best.pt`, epoch 60)

| split | images | precision | recall | mAP@0.5 | mAP@0.5:0.95 |
|---|---:|---:|---:|---:|---:|
| val | 1,204 | 0.620 | 0.575 | **0.580** | 0.451 |
| test | 3,181 | 0.624 | 0.574 | **0.577** | 0.422 |

Headline: **test mAP@0.5 = 0.577, mAP@0.5:0.95 = 0.422.** Val and test agree closely, so model selection on val did not overfit it.

### Per-class AP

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

- **Strongest:** dog, bus, truck, motorcycle and bicycle: large, distinctive objects with plenty of training boxes.
- **Weakest:** bench (only 6 val / 15 test instances, and Open Images' val/test bench annotations are sparse), street light (thin, often tiny poles) and table/chair (heavily occluded indoor clutter). Person recall is limited by crowded scenes, since group-of boxes were excluded from training.
- Stairs, the most safety-critical class, reaches 0.60 AP@0.5 on test. It is the first class to improve with more data.

### Size and quantisation (val split)

| model | size (MB) | val mAP@0.5 | val mAP@0.5:0.95 | Δ mAP@0.5 vs FP32 |
|---|---:|---:|---:|---:|
| PyTorch FP32 (`best.pt`) | 22.49 | 0.580 | 0.451 | +0.000 |
| TFLite FP16 | 22.37 | 0.582 | 0.450 | +0.002 |
| TFLite INT8, dynamic range (weights only, no calibration) | 11.4 | 0.577 | 0.446 | -0.003 |
| TFLite INT8, full integer (val-calibrated), float I/O | 11.49 | 0.566 | 0.421 | -0.014 |
| TFLite INT8, full integer (val-calibrated), int8 I/O ✅ shipped | 11.49 | 0.567 | 0.421 | -0.013 |

The app ships the **full-INT8 model with int8 input/output** (11.5 MB, about half the FP16 size). It loses 0.013 val mAP@0.5 against PyTorch. Calibration used 300 val images, preprocessed exactly as in the app (letterbox, RGB, /255). Dynamic-range INT8 is slightly more accurate at the same size, but it keeps activations in float. Full INT8 runs integer kernels end to end, which is what makes it fast on phone CPUs, so it is the one to ship unless on-device FPS shows no gain.

Training curves and diagnostics: [results](runs/lumos-nav/results.png), [PR curve](runs/lumos-nav/BoxPR_curve.png), [confusion matrix](runs/lumos-nav/confusion_matrix_normalized.png).

### On-phone performance

Measured with the in-app debug overlay (tap the **speedometer icon** in the top-right corner) or the `Lumos perf:` log line (`adb logcat | grep "Lumos perf"`).

| Phone | SoC | Model | FPS (end-to-end) | Inference (ms) | Pre / post (ms) |
|---|---|---|---:|---:|---:|
| _TODO_ | _TODO_ | INT8, 320 | _TODO_ | _TODO_ | _TODO_ |

## 6. Build and run

Requirements: Flutter 3.35+, Android SDK (minSdk 24), and an Android phone with USB debugging on.

```bash
git clone https://github.com/sanchita-suni/Lumos.git
cd Lumos
flutter pub get
flutter test                 # decoder, NMS, preprocessing, alert-policy and widget tests
flutter run --release        # on a connected phone
# or build APKs (one per CPU architecture; most phones need arm64-v8a, ~33 MB):
flutter build apk --release --split-per-abi
# → build/app/outputs/flutter-apk/app-arm64-v8a-release.apk
adb install -r build/app/outputs/flutter-apk/app-arm64-v8a-release.apk
```

Reproduce the ML side (Python 3.11, `pip install ultralytics==8.3.194`; the export also needs TensorFlow and onnx2tf):

```bash
python scripts/dataset_stats.py                         # results/dataset_stats.json
python scripts/evaluate.py --splits val test            # results/metrics_pt_{val,test}.json
python scripts/export_tflite.py                         # exports/*.tflite, results/exports.json
python scripts/evaluate.py --weights exports/lumos_int8.tflite --splits val --tag int8
python scripts/make_results_table.py                    # results/RESULTS.md
```

**Using it:** hold the phone upright at chest height, camera facing forward. Tap the large **START** button at the bottom (with TalkBack on, double-tap it). Lumos says "Navigation started" and then announces obstacles. Tap **STOP** to pause. The screen stays awake while navigating.

## 7. Limitations

- **No distance.** "Close" is estimated from box height, which depends on object size and camera angle. It is a heuristic, not a measurement.
- **2-D only.** Kerbs, potholes, low branches and drop-offs are not among the classes, and a detector cannot tell whether an obstacle is actually in the walking path.
- **Dataset bias.** Open Images is mostly well-lit Flickr photography taken at eye level. Night, rain, motion blur and Indian street scenes (auto-rickshaws, street vendors, cattle) are under-represented.
- **Small classes.** Bench, traffic sign, stairs and traffic light have few validation instances. Their APs are the least reliable, and stairs, the class that matters most for safety, would benefit from more data.
- **Not a mobility aid.** Lumos is a research prototype and must not replace a cane, a guide dog or orientation and mobility training.

## 8. Next steps

- **Metric depth with Depth Anything V2.** Run a metric-depth model on the detected boxes so alerts can say *"chair, 2 metres, left"* and "close" becomes a real distance threshold. I have already converted Depth Anything V2 Small (metric, indoor / Hypersim) to TFLite (FP16 at 50 MB, INT8 weights at 26 MB). Still to do: on-phone latency at a lower input resolution, running depth every few frames, and an outdoor (Virtual KITTI) variant for street use.
- **Tracking** (e.g. ByteTrack) to announce *approaching* objects rather than merely present ones, and to estimate time to contact.
- **More data for stairs, kerbs and Indian street scenes**, and a user study with visually impaired participants to tune verbosity.
- **NNAPI / GPU delegate** benchmarks, and a smaller YOLOv8n variant for low-end phones.
- Spatial audio or stereo panning for direction, and Hindi / Kannada voice prompts.

## 9. Credits

The first version of Lumos was built with my team of four at **Hackoween 2025**, where it placed in the **Top 15**. That version was a React Native app and is preserved on the [`v1-react-native`](https://github.com/sanchita-suni/Lumos/tree/v1-react-native) branch. This Flutter version, including the custom dataset, model training, quantisation and on-device pipeline, is my own continuation of the project.

- [Ultralytics YOLOv8](https://github.com/ultralytics/ultralytics) (AGPL-3.0)
- [Open Images Dataset V7](https://storage.googleapis.com/openimages/web/index.html) (annotations CC BY 4.0, images CC BY 2.0 as listed)
- [tflite_flutter](https://pub.dev/packages/tflite_flutter) / Google AI Edge LiteRT
- [flutter_tts](https://pub.dev/packages/flutter_tts), [camera](https://pub.dev/packages/camera), [vibration](https://pub.dev/packages/vibration), [wakelock_plus](https://pub.dev/packages/wakelock_plus)
- [Depth Anything V2](https://github.com/DepthAnything/Depth-Anything-V2) (planned)

## License

Lumos is released under the [GNU Affero General Public License v3.0](LICENSE) (AGPL-3.0), because the detector is trained with, and derived from, [Ultralytics YOLOv8](https://github.com/ultralytics/ultralytics), which is AGPL-3.0. The Open Images annotations used for training are CC BY 4.0 (Google LLC), and the images are listed as CC BY 2.0. See [Dataset](#3-dataset-lumos-nav).
