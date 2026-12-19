import java.net.URI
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
    FileInputStream(keystorePropertiesFile).use { keystoreProperties.load(it) }
}

android {
    namespace = "com.svrtuition.app"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    buildFeatures { resValues = true }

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

    flavorDimensions += "env"
    productFlavors {
        create("prod") {
            dimension = "env"
            resValue("string", "app_name", "SVR Tuition")
            manifestPlaceholders["appAuthScheme"] = "svrtuition"
            manifestPlaceholders["appLinkHost"] = "svr-tuition.vercel.app"
        }
        create("staging") {
            dimension = "env"
            applicationIdSuffix = ".staging"
            versionNameSuffix = "-staging"
            resValue("string", "app_name", "SVR Tuition (Staging)")
            manifestPlaceholders["appAuthScheme"] = "svrtuition-staging"
            manifestPlaceholders["appLinkHost"] = resolveStagingApiHost()
        }
    }
}

fun parseDartDefines(): Map<String, String> =
    providers.gradleProperty("dart-defines").orNull.orEmpty()
        .split(",").filter { it.isNotEmpty() }.associate {
            val entry = String(Base64.getDecoder().decode(it), Charsets.UTF_8)
            entry.substringBefore("=") to entry.substringAfter("=", "")
        }

fun resolveStagingApiHost(): String {
    val raw = parseDartDefines()["API_URL"].orEmpty().trim()
    val host = runCatching { URI(raw).host }.getOrNull()?.lowercase().orEmpty()
    return if (host.isNotBlank() && host != "svr-tuition.vercel.app" && host != "www.svr-tuition.vercel.app") {
        host
    } else {
        "staging.invalid"
    }
}

flutter {
    source = "../.."
}

dependencies {
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.5")
}

tasks.matching { it.name == "preProdReleaseBuild" }.configureEach {
    doFirst {
        val signing = android.signingConfigs.getByName("release")
        check(signing.storeFile?.isFile == true) {
            "Release requires android/key.properties with all four signing fields and an existing upload keystore."
        }
        val config = parseDartDefines()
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

tasks.matching { it.name.startsWith("preStaging") && it.name.endsWith("Build") }.configureEach {
    doFirst {
        val config = parseDartDefines()
        check(config["APP_ENV"]?.trim()?.lowercase() == "staging") {
            "Staging Android builds require APP_ENV=staging via --dart-define-from-file=env.staging.json."
        }
        val supabaseUrl = config["SUPABASE_URL"].orEmpty().trim()
        val apiUrl = config["API_URL"].orEmpty().trim()
        val anonKey = config["SUPABASE_ANON_KEY"].orEmpty().trim()
        check(supabaseUrl.startsWith("http") && !supabaseUrl.contains("vgdlqzytxbgphqfkqfyl") && !supabaseUrl.contains("YOUR-STAGING-PROJECT-REF")) {
            "Staging build requires a non-production, non-placeholder SUPABASE_URL."
        }
        check(anonKey.length > 20 && !anonKey.startsWith("your_")) {
            "Staging build requires a valid staging SUPABASE_ANON_KEY."
        }
        check(apiUrl.startsWith("http") && !apiUrl.contains("svr-tuition.vercel.app")) {
            "Staging build requires a non-production API_URL."
        }
        val stagingGoogleServices = file("src/staging/google-services.json")
        check(stagingGoogleServices.isFile) {
            "Staging Android builds require android/app/src/staging/google-services.json configured for com.svrtuition.app.staging."
        }
        val firebase = JsonSlurper().parse(stagingGoogleServices) as Map<*, *>
        check((firebase["client"] as List<*>).any {
            val info = (it as Map<*, *>)["client_info"] as Map<*, *>
            (info["android_client_info"] as? Map<*, *>)?.get("package_name") == "com.svrtuition.app.staging"
        }) { "Staging google-services.json must match com.svrtuition.app.staging." }
    }
}
