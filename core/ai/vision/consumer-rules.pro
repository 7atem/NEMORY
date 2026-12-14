# ProGuard rules for :core:ai:vision

# ONNX Runtime (Arabic OCR) calls back into these classes from JNI.
-keep class ai.onnxruntime.** { *; }
