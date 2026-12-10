"""Checks the app's face alignment + SFace input against OpenCV's reference pipeline.

Usage (from mobile/):
  python tool/face_parity/face_parity.py prepare <dir>
  flutter test test/face_parity_test.dart --dart-define=FAJR_PARITY_DIR=<dir>
  python tool/face_parity/face_parity.py compare <dir> assets/models/face_recognition_sface_2021dec_int8.onnx

Needs numpy, opencv-python-headless (with FaceRecognizerSF) and onnxruntime.
"""
import json
import math
import sys
from pathlib import Path

import numpy as np

W, H = 480, 640
TEMPLATE = np.array([[38.2946, 51.6963], [73.5318, 51.5014], [56.0252, 71.7366],
                     [41.5493, 92.3655], [70.7299, 92.2041]])
CASES = [  # (scale, rotation deg, centre x, centre y)
    (2.2, 0, 240, 300), (1.6, 12, 210, 330), (2.8, -18, 260, 280), (1.3, 5, 300, 360),
]


def prepare(out: Path):
    out.mkdir(parents=True, exist_ok=True)
    rng = np.random.default_rng(7)
    yy, xx = np.mgrid[0:H, 0:W]
    img = np.stack([
        128 + 100 * np.sin(xx / 23.0) * np.cos(yy / 31.0),
        128 + 90 * np.cos((xx + yy) / 17.0),
        128 + 80 * np.sin(yy / 11.0 + xx / 41.0),
    ], axis=-1) + rng.normal(0, 18, (H, W, 3))
    img = np.clip(img, 0, 255).astype(np.uint8)  # RGB
    (out / "image.rgb").write_bytes(img.tobytes())
    cases = []
    for s, deg, cx, cy in CASES:
        r = math.radians(deg)
        rot = np.array([[math.cos(r), -math.sin(r)], [math.sin(r), math.cos(r)]])
        pts = (TEMPLATE - 56) @ rot.T * s + [cx, cy]
        pts += rng.normal(0, 1.5, pts.shape)  # landmark jitter, like a real detector
        cases.append(pts.round(3).tolist())
    (out / "cases.json").write_text(json.dumps({"width": W, "height": H, "cases": cases}))
    print(f"prepared {len(cases)} cases in {out}")


def compare(out: Path, model: str):
    import cv2
    import onnxruntime as ort

    meta = json.loads((out / "cases.json").read_text())
    rgb = np.frombuffer((out / "image.rgb").read_bytes(), np.uint8).reshape(meta["height"], meta["width"], 3)
    bgr = rgb[:, :, ::-1].copy()
    rec = cv2.FaceRecognizerSF.create(model, "")
    opts = ort.SessionOptions()
    opts.log_severity_level = 3
    sess = ort.InferenceSession(model, opts)
    ok = True
    for i, pts in enumerate(meta["cases"]):
        box = np.array([[0, 0, 0, 0, *np.array(pts).ravel(), 1.0]], np.float32)
        aligned = rec.alignCrop(bgr, box)
        blob = cv2.dnn.blobFromImage(aligned, 1.0, (112, 112), (0, 0, 0), swapRB=True)
        dart = np.fromfile(out / f"tensor_{i}.f32", np.float32).reshape(1, 3, 112, 112)
        pix = np.abs(blob - dart)
        same = float(np.mean(pix == 0))
        f_cv = rec.feature(aligned).ravel()
        f_dart = sess.run(None, {"data": dart})[0].ravel()
        cos = float(f_cv @ f_dart / np.linalg.norm(f_cv) / np.linalg.norm(f_dart))
        # Pixels must match the reference (ties may round differently: float32 vs float64).
        good = same >= 0.995 and pix.max() <= 1
        ok &= good
        print(f"case {i}: identical pixels {same * 100:.2f}% (max diff {pix.max():.0f}) | "
              f"feature cosine vs OpenCV {cos:.5f} | {'OK' if good else 'FAIL'}")
    print("PARITY OK" if ok else "PARITY FAILED")
    sys.exit(0 if ok else 1)


if __name__ == "__main__":
    cmd, d = sys.argv[1], Path(sys.argv[2])
    prepare(d) if cmd == "prepare" else compare(d, sys.argv[3])
