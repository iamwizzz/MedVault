# Preserve TDLib Java/JNI bindings & callbacks
-keep class org.drinkless.tdlib.** { *; }
-dontwarn org.drinkless.tdlib.**

# Preserve MedVault app models, Room entities, and BuildConfig
-keep class com.medvault.app.BuildConfig { *; }
-keep class * extends androidx.room.RoomDatabase { *; }
-keep @androidx.room.Entity class com.medvault.app.** { *; }
-keepclassmembers class com.medvault.app.** {
    @androidx.room.* <fields>;
    @androidx.room.* <methods>;
}

# Preserve Media3 ExoPlayer reflection/constructors
-keep class androidx.media3.** { *; }
-dontwarn androidx.media3.**

# Preserve Google Play Services Auth
-keep class com.google.android.gms.** { *; }
-dontwarn com.google.android.gms.**

# Keep Kotlin coroutines & Compose runtime metadata
-keepnames class kotlinx.coroutines.internal.MainDispatcherFactory {}
-keepnames class kotlinx.coroutines.CoroutineExceptionHandler {}
-dontwarn kotlinx.coroutines.**
