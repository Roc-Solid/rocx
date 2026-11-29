# R8's rules for the shell: the activity, and what the native library calls and is called by.
-keep class dev.rocx.phone.** { *; }
# The certificate check's Kotlin half (rustls-platform-verifier, D-165), called through JNI.
-keep class org.rustls.platformverifier.** { *; }
-dontwarn org.jetbrains.annotations.**
# Names kept, so the APK's classes say what they are (the spike's evidence lists them).
-dontobfuscate
