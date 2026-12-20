plugins {
  id("com.android.application")
  id("org.jetbrains.kotlin.android")
}

android {
  namespace = "com.synctheater.client"
  compileSdk = 36

  defaultConfig {
    applicationId = "com.synctheater.client"
    minSdk = 28
    targetSdk = 36
    versionCode = 1
    versionName = "0.1.0"

    externalNativeBuild {
      cmake {
        cppFlags("-std=c++20 -Wall -Wextra")
      }
    }
  }

  buildTypes {
    release {
      isMinifyEnabled = false
    }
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
}
