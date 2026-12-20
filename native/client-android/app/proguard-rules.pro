-keepclasseswithmembernames,includedescriptorclasses class * {
    native <methods>;
}

-keep class com.synctheater.client.NativeSyncClient {
    *;
}

-keep class com.synctheater.client.SyncPlaybackService {
    *;
}

-keep class com.synctheater.client.MainActivity {
    *;
}

-keep class com.journeyapps.barcodescanner.** {
    *;
}

-keep class com.google.zxing.** {
    *;
}

-dontwarn com.journeyapps.barcodescanner.**
-dontwarn com.google.zxing.**
