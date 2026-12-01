import java.io.FileInputStream
import java.util.Properties

plugins {
    id("com.android.application")
    // START: FlutterFire Configuration
    id("com.google.gms.google-services")
    // END: FlutterFire Configuration
    id("kotlin-android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val keystorePropertiesFile = rootProject.file("key.properties")
val keystoreProperties = Properties()
if (keystorePropertiesFile.exists()) {
    keystoreProperties.load(FileInputStream(keystorePropertiesFile))
}

android {
    namespace = "com.foitifinder.app"
    compileSdk = 36
    ndkVersion = "29.0.13599879"

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_11
        targetCompatibility = JavaVersion.VERSION_11
    }

    kotlinOptions {
        jvmTarget = JavaVersion.VERSION_11.toString()
    }

    defaultConfig {
        //PERMANENT ONCE PUBLISHED. Play keys a listing to this string for
        //life: it cannot be changed later, and shipping under a different one
        //means a new listing with no installs, no reviews and no update path
        //for anybody already on the old build. It was com.example.foitifinder,
        //which Play refuses outright - the example prefix is reserved.
        //
        //CHANGING IT INVALIDATES THE FIREBASE CONFIG AND THE API KEY
        //RESTRICTION, both of which are keyed to the package name. See
        //docs/release.md.
        applicationId = "com.foitifinder.app"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        create("release") {
            keyAlias = keystoreProperties.getProperty("keyAlias")
            keyPassword = keystoreProperties.getProperty("keyPassword")
            val storeFilePath = keystoreProperties.getProperty("storeFile")
            if (storeFilePath != null) {
                storeFile = file(storeFilePath)
            }
            storePassword = keystoreProperties.getProperty("storePassword")
        }
    }

    buildTypes {
        getByName("release") {
            //key.properties and the keystore are gitignored, so a machine without
            //them (fresh clone, second PC) can't sign with the real key. Fall back
            //to the debug key there so release builds still run for testing.
            //Never distribute an APK built that way.
            //NEVER ON CI, though. The release workflow publishes what it builds,
            //so there the fallback would hand people a debug-signed APK (which
            //cannot update a properly signed install). GitHub sets CI=true.
            signingConfig = if (keystorePropertiesFile.exists()) {
                signingConfigs.getByName("release")
            } else if (System.getenv("CI") == "true") {
                throw GradleException(
                    "key.properties not found at ${keystorePropertiesFile.path} - " +
                    "a CI build must be signed with the release key"
                )
            } else {
                logger.warn("key.properties not found: signing the release build with the DEBUG key (testing only)")
                signingConfigs.getByName("debug")
            }
            
            isMinifyEnabled = false
            isShrinkResources = false
        }
    }
}

tasks.withType<JavaCompile> {
    options.compilerArgs.add("-Xlint:deprecation")
}

flutter {
    source = "../.."
}
