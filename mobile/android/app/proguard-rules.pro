# ML Kit pose detection: R8 stripped classes it reaches by reflection, so every
# camera frame failed in InputImage.fromByteArray (NullPointerException on getClass).
-keep class com.google.mlkit.** { *; }
-keep class com.google.android.gms.internal.mlkit_vision_** { *; }
-keep class com.google.android.gms.internal.mlkit_common.** { *; }
-keep class com.google_mlkit_commons.** { *; }
-keep class com.google_mlkit_pose_detection.** { *; }
-dontwarn com.google.mlkit.**
