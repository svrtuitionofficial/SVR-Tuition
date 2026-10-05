# Flutter
-keep class io.flutter.** { *; }
-keep class io.flutter.plugins.** { *; }
-dontwarn io.flutter.embedding.**

# AndroidX WorkManager
-keep class androidx.work.** { *; }
-keep class androidx.work.impl.** { *; }

# flutter_web_auth_2
-keep class com.linusu.flutter_web_auth_2.** { *; }

# Firebase / Play services
-keep class com.google.firebase.** { *; }
-keep class com.google.android.gms.** { *; }
-dontwarn com.google.android.play.core.**

# flutter_local_notifications (Gson reflection)
-keep class com.dexterous.** { *; }
-keepattributes *Annotation*
-keep class * extends com.google.gson.TypeAdapter
-keep class * implements com.google.gson.TypeAdapterFactory
-keep class * implements com.google.gson.JsonSerializer
-keep class * implements com.google.gson.JsonDeserializer

# workmanager
-keep class be.tramckrijte.workmanager.** { *; }
-keep class dev.fluttercommunity.workmanager.** { *; }

# local_auth / biometric
-keep class androidx.biometric.** { *; }

# Sentry
-keep class io.sentry.** { *; }

# Kotlin metadata
-keep class kotlin.Metadata { *; }

