import java.util.Base64
import groovy.json.JsonSlurper
import java.util.Properties
import java.io.FileInputStream

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
    id("com.google.gms.google-services")
}

// Release signing: android/key.properties (gitignored) with storeFile/storePassword/keyAlias/keyPassword.
val keystoreProperties = Properties()
val keystorePropertiesFile = rootProject.file("key.properties")
if (keystorePropertiesFile.exists()) {
    keystoreProperties.load(FileInputStream(keystorePropertiesFile))
}

android {
    namespace = "com.svrtuition.app"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        isCoreLibraryDesugaringEnabled = true
        sourceCompatibility = JavaVersion.VERSION_21
        targetCompatibility = JavaVersion.VERSION_21
    }

    defaultConfig {
        applicationId = "com.svrtuition.app"
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        multiDexEnabled = true
    }

    signingConfigs {
        create("release") {
            if (listOf("keyAlias", "keyPassword", "storeFile", "storePassword").all {
                    !keystoreProperties.getProperty(it).isNullOrBlank()
                }) {
                keyAlias = keystoreProperties["keyAlias"] as String
                keyPassword = keystoreProperties["keyPassword"] as String
                storeFile = file(keystoreProperties["storeFile"] as String)
                storePassword = keystoreProperties["storePassword"] as String
                enableV1Signing = true
                enableV2Signing = true
            }
        }
    }

    buildTypes {
        release {
            signingConfig = signingConfigs.getByName("release")
            isMinifyEnabled = false
            isShrinkResources = false
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro")
        }
    }
}

flutter {
    source = "../.."
}

dependencies {
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.5")
}

tasks.matching { it.name == "preReleaseBuild" }.configureEach {
    doFirst {
        val signing = android.signingConfigs.getByName("release")
        check(signing.storeFile?.isFile == true) {
            "Release requires android/key.properties with all four signing fields and an existing upload keystore."
        }
        val config = providers.gradleProperty("dart-defines").orNull.orEmpty()
            .split(",").filter { it.isNotEmpty() }.associate {
                val entry = String(Base64.getDecoder().decode(it), Charsets.UTF_8)
                entry.substringBefore("=") to entry.substringAfter("=", "")
            }
        val project = "vgdlqzytxbgphqfkqfyl"
        check(config["SUPABASE_URL"] == "https://$project.supabase.co" &&
              config["API_URL"]?.removeSuffix("/") == "https://svr-tuition.vercel.app") {
            "Supply production SUPABASE_URL and API_URL using --dart-define-from-file."
        }
        val key = config["SUPABASE_ANON_KEY"].orEmpty()
        val valid = runCatching {
            val segments = key.split(".")
            val claims = JsonSlurper().parseText(
                String(Base64.getUrlDecoder().decode(segments[1]), Charsets.UTF_8)
            ) as Map<*, *>
            segments.size == 3 && segments.all { it.matches(Regex("[A-Za-z0-9_-]+")) } &&
                claims["role"] == "anon" && claims["ref"] == project &&
                (claims["exp"] as Number).toLong() > System.currentTimeMillis() / 1000
        }.getOrDefault(false)
        check(valid) { "Expected the production project's unexpired legacy anon key." }
        val firebase = JsonSlurper().parse(file("google-services.json")) as Map<*, *>
        check((firebase["client"] as List<*>).any {
            val info = (it as Map<*, *>)["client_info"] as Map<*, *>
            (info["android_client_info"] as? Map<*, *>)?.get("package_name") == "com.svrtuition.app"
        }) { "Firebase client must match com.svrtuition.app." }
    }
}
