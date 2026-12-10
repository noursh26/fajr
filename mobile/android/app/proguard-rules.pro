# Keep ONNX Runtime native bindings (face recognition model, flutter_onnxruntime):
# its JNI code looks classes and fields up by name, which R8 would otherwise rename.
-keep class ai.onnxruntime.** { *; }
-dontwarn ai.onnxruntime.**
-keep class com.masicai.flutteronnxruntime.** { *; }

# Keep Google ML Kit Face Detection
-keep class com.google.mlkit.** { *; }
-dontwarn com.google.mlkit.**
-dontwarn com.google.android.gms.**

# Keep AndroidX WorkManager, Flutter Secure Storage & BLE Peripheral Pigeon bridge
-keep class androidx.work.** { *; }
-keep class com.rohit.ble_peripheral.** { *; }
-dontwarn javax.annotation.**
-dontwarn com.google.errorprone.annotations.**
