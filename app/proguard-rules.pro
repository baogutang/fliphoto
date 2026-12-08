# R8 rules for the release and perf builds.
#
# Compose, Media3, Coil and kotlinx-coroutines ship their own consumer rules; the app uses no
# reflection, serialization or JNI of its own, so nothing needs keeping here.

# Keep file and line numbers in stack traces (`fp log`), with the source file name hidden.
-keepattributes SourceFile,LineNumberTable
-renamesourcefileattribute SourceFile
