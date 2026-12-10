# Keep TensorFlow Lite native bindings (tflite_flutter)
-keep class org.tensorflow.lite.** { *; }
-dontwarn org.tensorflow.lite.**

# Keep Google ML Kit Face Detection
-keep class com.google.mlkit.** { *; }
-dontwarn com.google.mlkit.**
-dontwarn com.google.android.gms.**

# Keep AndroidX WorkManager & Flutter Secure Storage
-keep class androidx.work.** { *; }
-dontwarn javax.annotation.**
-dontwarn com.google.errorprone.annotations.**
