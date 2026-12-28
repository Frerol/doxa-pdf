// SPDX-License-Identifier: GPL-3.0-or-later

group = "io.github.frerol.doxapdf.doxa_platform"
version = "1.0-SNAPSHOT"

buildscript {
    val kotlinVersion = "2.4.20"
    repositories {
        google()
        mavenCentral()
    }

    dependencies {
        classpath("com.android.tools.build:gradle:9.3.1")
        classpath("org.jetbrains.kotlin:kotlin-gradle-plugin:$kotlinVersion")
    }
}

allprojects {
    repositories {
        google()
        mavenCentral()
    }
}

plugins {
    id("com.android.library")
}

// Tesseract is built from source into third_party/tesseract (ADR-0007).
val tesseract = rootProject.file("../../third_party/tesseract")

val checkTesseract by tasks.registering {
    description = "Fails early when Tesseract has not been built."
    val marker = tesseract.resolve("jniLibs/arm64-v8a/libtesseract.so")
    doLast {
        if (!marker.exists()) {
            throw GradleException(
                "Tesseract not found in $marker. " +
                    "Run tools/build_tesseract.sh from the repository root.",
            )
        }
    }
}

tasks.named("preBuild") { dependsOn(checkTesseract) }

android {
    namespace = "io.github.frerol.doxapdf.doxa_platform"

    compileSdk = 36

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    sourceSets {
        getByName("main") {
            java.srcDirs("src/main/kotlin", tesseract.resolve("java"))
            jniLibs.srcDir(tesseract.resolve("jniLibs"))
            assets.srcDir(tesseract.resolve("assets"))
        }
        getByName("test") {
            java.srcDirs("src/test/kotlin")
        }
    }

    defaultConfig {
        minSdk = 24
        consumerProguardFiles("consumer-rules.pro")
    }

    testOptions {
        unitTests {
            isIncludeAndroidResources = true
            all {
                it.useJUnitPlatform()

                it.outputs.upToDateWhen { false }

                it.testLogging {
                    events("passed", "skipped", "failed", "standardOut", "standardError")
                    showStandardStreams = true
                }
            }
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

dependencies {
    testImplementation("org.jetbrains.kotlin:kotlin-test")
}
