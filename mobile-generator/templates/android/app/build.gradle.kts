plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
{{#if FEATURE_PUSH}}
    id("com.google.gms.google-services")
{{/if}}
}

android {
    namespace = "{{PACKAGE_NAME}}"
    compileSdk = {{TARGET_SDK}}

    defaultConfig {
        applicationId = "{{PACKAGE_NAME}}"
        minSdk = {{MIN_SDK}}
        targetSdk = {{TARGET_SDK}}
        versionCode = {{VERSION_CODE}}
        versionName = "{{VERSION_NAME}}"

        buildConfigField("String", "BASE_URL", "\"{{BASE_URL}}\"")
        buildConfigField("String[]", "ALLOWED_HOSTS", "new String[]{{{ALLOWED_HOSTS_KT}}}")
        buildConfigField("boolean", "PULL_TO_REFRESH", "{{FEATURE_PULL_TO_REFRESH}}")
        buildConfigField("boolean", "FILE_DOWNLOAD", "{{FEATURE_FILE_DOWNLOAD}}")
    }

    // Keystore repoda tutulmaz; yol ve şifreler ortam değişkenlerinden okunur.
    signingConfigs {
        create("release") {
            System.getenv("B2B_KEYSTORE_PATH")?.let { storeFile = file(it) }
            storePassword = System.getenv("B2B_KEYSTORE_PASSWORD")
            keyAlias = System.getenv("B2B_KEY_ALIAS")
            keyPassword = System.getenv("B2B_KEY_PASSWORD")
        }
    }

    buildTypes {
        release {
            isMinifyEnabled = true
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro")
            signingConfig = signingConfigs.getByName("release")
        }
    }

    buildFeatures { buildConfig = true }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    kotlinOptions { jvmTarget = "17" }
}

dependencies {
    implementation("androidx.core:core-ktx:1.15.0")
    implementation("androidx.appcompat:appcompat:1.7.0")
    implementation("androidx.swiperefreshlayout:swiperefreshlayout:1.1.0")
    implementation("androidx.core:core-splashscreen:1.0.1")
{{#if FEATURE_PUSH}}
    implementation(platform("com.google.firebase:firebase-bom:33.7.0"))
    implementation("com.google.firebase:firebase-messaging")
{{/if}}
}
