# نموذج التعرف على الوجه (على الجهاز، بلا إنترنت)

| الملف | المصدر | الترخيص | الحجم |
| :--- | :--- | :--- | :--- |
| `face_recognition_sface_2021dec_int8.onnx` | [OpenCV Zoo — SFace](https://huggingface.co/opencv/opencv_zoo/tree/main/models/face_recognition_sface) | Apache-2.0 (`LICENSE-sface.txt`) | 9.9 MB |

- SHA-256: `2b0e941e6f16cc048c20aee0c8e31f569118f65d702914540f7bfdc14048d78a`
- الإدخال `data` بشكل `1×3×112×112` (RGB، قيم 0..255) بعد محاذاة الوجه على 5 نقاط بنفس قالب OpenCV `alignCrop`؛ الإخراج `fc1` متجه 128 بُعداً.
- يُشغَّل عبر `flutter_onnxruntime` (يتطلب iOS 16+ وAndroid 5+). يُحسب المتجه للصورة ومرآتها ثم يُؤخذ المتوسط.
- إصدار المتجه المُرسل للخادم: `sface_2021dec_int8_flip`، وعتباته في `lib/core/ai/face_model_spec.dart` و`CryptoEnvelopeService::FACE_MODELS` (يجب أن تبقى متطابقة).
- إن غاب الملف يعمل التطبيق بالمتجه الهندسي الاحتياطي `mlkit_geometry_v1` (أضعف بكثير في تمييز الهوية).
