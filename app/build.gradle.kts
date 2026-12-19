import java.util.Properties

plugins {
    alias(libs.plugins.android.application)
}

// module.prop is the single source of truth for the version: LSPosed shows it, the APK copies it,
// and CI publishes every new version as the GitHub release "v<version>" and, in the Xposed Modules
// Repository, as the release tagged "<versionCode>-<version>".
val moduleProp = Properties().apply {
    load(providers.fileContents(layout.projectDirectory.file("src/main/resources/META-INF/xposed/module.prop")).asText.get().reader())
}

android {
    namespace = "com.example.nolockqs"
    compileSdk {
        version = release(37) { minorApiLevel = 2 }
    }

    defaultConfig {
        // Must match the module's repository name in the Xposed Modules Repository
        // (github.com/Xposed-Modules-Repo/io.github.i2B4G10.NoLockQS), which lists it by package name.
        applicationId = "io.github.i2B4G10.NoLockQS"
        minSdk = 35
        targetSdk = 37
        versionCode = moduleProp.getProperty("versionCode").trim().toInt()
        versionName = moduleProp.getProperty("version").trim()
    }

    signingConfigs {
        // CI passes the release key from the NOLOCKQS_KEYSTORE_* repository secrets (.github/workflows/android.yml).
        providers.environmentVariable("NOLOCKQS_KEYSTORE_FILE").orNull?.let { keystore ->
            create("release") {
                storeFile = file(keystore)
                storePassword = providers.environmentVariable("NOLOCKQS_KEYSTORE_PASSWORD").orNull
                keyAlias = providers.environmentVariable("NOLOCKQS_KEY_ALIAS").orNull
                keyPassword = providers.environmentVariable("NOLOCKQS_KEY_PASSWORD").orNull
            }
        }
    }

    buildTypes {
        release {
            optimization {
                enable = false
            }
            // Without a release key, sign with the debug key so the APK stays installable.
            signingConfig = signingConfigs.findByName("release") ?: signingConfigs.getByName("debug")
        }
    }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_11
        targetCompatibility = JavaVersion.VERSION_11
    }
    buildFeatures {
        viewBinding = true
        buildConfig = true
    }
    androidResources {
        // Lists the app's languages (res/resources.properties names the default) so Android's
        // per-app language setting offers them.
        generateLocaleConfig = true
    }
}

dependencies {
    compileOnly(libs.libxposed.api)
    // Connects the app to the framework, which shares the feature switches with the hooks.
    implementation(libs.libxposed.service)
    implementation(libs.androidx.appcompat)
    implementation(libs.androidx.constraintlayout)
    implementation(libs.androidx.core.ktx)
    implementation(libs.material)
}
