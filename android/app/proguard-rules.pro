# The SDK binds JNI callbacks by their original names.
-keep class com.zego.** { *; }
-keep class im.zego.** { *; }

# The PCM bridge exports JNI symbols with this original Java class name.
-keep class com.ryanheise.just_audio.KugouBassNativeBridge { *; }
-keep class com.ryanheise.just_audio.KugouIsolateNativeBridge { *; }
-keep class com.ryanheise.just_audio.KugouLityNativeBridge { *; }
-keep class com.ryanheise.just_audio.KugouPanoramaNativeBridge { *; }
-keep class com.ryanheise.just_audio.KugouArNativeBridge { *; }
-keep class com.ryanheise.just_audio.KugouRotateNativeBridge { *; }
-keep class com.ryanheise.just_audio.KugouCreativeNativeBridge { *; }
-keep class com.ryanheise.just_audio.KugouVirtualizerNativeBridge { *; }
-keep class com.ryanheise.just_audio.KugouPlusNativeBridge { *; }
