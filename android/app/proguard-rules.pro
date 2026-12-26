-keep class com.example.piliplus.AndroidHelper { public *; }
-keep class com.example.piliplus.AndroidHelper$ToDart { public *; }

# Names and methods accessed by ONNX Runtime JNI.
-keep class ai.onnxruntime.** { *; }
