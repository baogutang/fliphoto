# R8 rules for the release and perf builds.
#
# Compose, Media3, Coil and kotlinx-coroutines ship consumer rules.
# LiteRT also ships annotation-based JNI rules.

# Keep file and line numbers in stack traces (`fp log`), with the source file name hidden.
-keepattributes SourceFile,LineNumberTable
-renamesourcefileattribute SourceFile

# LiteRT native code resolves these tensor types by their Java names.
-keep class org.tensorflow.lite.DataType { *; }
-keep class org.tensorflow.lite.TensorImpl { *; }
