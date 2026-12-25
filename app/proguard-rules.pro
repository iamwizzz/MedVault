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

# Media3 and Play Services ship their own consumer ProGuard rules.
-dontwarn androidx.media3.**
-dontwarn com.google.android.gms.**

# Keep Kotlin coroutines & Compose runtime metadata
-keepnames class kotlinx.coroutines.internal.MainDispatcherFactory {}
-keepnames class kotlinx.coroutines.CoroutineExceptionHandler {}
-dontwarn kotlinx.coroutines.**
