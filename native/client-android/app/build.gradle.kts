import java.util.Properties

plugins {
  id("com.android.application")
  id("org.jetbrains.kotlin.android")
  id("org.jetbrains.kotlin.plugin.compose")
}

val keystoreProps = Properties().apply {
  val f = rootProject.file("keystore.properties")
  if (f.exists()) {
    f.inputStream().use { load(it) }
  }
}

android {
  namespace = "com.synctheater.client"
  compileSdk = 36

  defaultConfig {
    applicationId = "com.synctheater.client"
    minSdk = 28
    targetSdk = 36
    versionCode = 5
    versionName = "1.0.1-host"

    externalNativeBuild {
      cmake {
        cppFlags("-std=c++20 -Wall -Wextra")
      }
    }
  }

  signingConfigs {
    create("release") {
      val storePath = keystoreProps.getProperty("storeFile")
      if (!storePath.isNullOrBlank() && rootProject.file(storePath).exists()) {
        storeFile = rootProject.file(storePath)
        storePassword = keystoreProps.getProperty("storePassword")
        keyAlias = keystoreProps.getProperty("keyAlias")
        keyPassword = keystoreProps.getProperty("keyPassword")
        enableV1Signing = true
        enableV2Signing = true
        enableV3Signing = true
      }
    }
  }

  buildTypes {
    debug {
      applicationIdSuffix = ".debug"
      versionNameSuffix = "-debug"
    }
    release {
      isMinifyEnabled = true
      isShrinkResources = true
      proguardFiles(
        getDefaultProguardFile("proguard-android-optimize.txt"),
        "proguard-rules.pro",
      )
      ndk {
        abiFilters += listOf("arm64-v8a", "armeabi-v7a")
      }
      val relConfig = signingConfigs.getByName("release")
      signingConfig = if (relConfig.storeFile != null) relConfig else signingConfigs.getByName("debug")
    }
  }

  buildFeatures {
    compose = true
  }

  compileOptions {
    sourceCompatibility = JavaVersion.VERSION_17
    targetCompatibility = JavaVersion.VERSION_17
  }

  kotlinOptions {
    jvmTarget = "17"
  }

  externalNativeBuild {
    cmake {
      path = file("src/main/cpp/CMakeLists.txt")
      version = "3.22.1"
    }
  }
}

dependencies {
  implementation("androidx.core:core-ktx:1.15.0")
  implementation("androidx.activity:activity-compose:1.9.3")
  implementation(platform("androidx.compose:compose-bom:2024.12.01"))
  implementation("androidx.compose.ui:ui")
  implementation("androidx.compose.ui:ui-tooling-preview")
  implementation("androidx.compose.material3:material3")
  implementation("androidx.compose.material:material-icons-extended")
  implementation("com.journeyapps:zxing-android-embedded:4.3.0")
}
