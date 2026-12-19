#!/usr/bin/env python3
"""Configure Flutter-generated Android Gradle files for signed Release APK builds.

Runs cleanly after `flutter create . --platforms=android --org app.fajr --no-overwrite`
so CI builds produce a properly signed, R8-shrunk, upgradeable Release APK without
fragile sed patches.
"""

from pathlib import Path
import re
import sys


def patch_app_build_gradle(path: Path) -> None:
    text = path.read_text(encoding="utf-8")

    # 1. Ensure Properties & FileInputStream imports + keystoreProperties loader exist
    header_imports = (
        "import java.util.Properties\n"
        "import java.io.FileInputStream\n"
    )
    if "import java.util.Properties" not in text:
        text = header_imports + text

    loader_block = (
        "\nval keystoreProperties = Properties()\n"
        "val keystorePropertiesFile = rootProject.file(\"key.properties\")\n"
        "if (keystorePropertiesFile.exists()) {\n"
        "    keystoreProperties.load(FileInputStream(keystorePropertiesFile))\n"
        "}\n"
    )
    if "keystorePropertiesFile" not in text:
        # Insert immediately before `android {`
        text = re.sub(r"\nandroid\s*\{", loader_block + "\nandroid {", text, count=1)

    # 2. Enforce minSdk = 24
    text = re.sub(r"minSdk\s*=\s*flutter\.minSdkVersion", "minSdk = 24", text)

    # 2b. Ship only the ARM ABIs that phones use. Plugin AARs (ONNX Runtime, ML Kit)
    # bundle x86_64 libraries too (~48 MB) even with `--target-platform`, which only
    # limits Flutter's own engine — so the app could never run on x86_64 anyway and
    # those libraries were dead weight.
    if "abiFilters" not in text:
        text = re.sub(
            r"(minSdk = 24\n)",
            # The Flutter Gradle plugin pre-fills every ABI it supports (x86_64 included),
            # so clear the list first: "+=" alone would only add to it.
            r'\1        ndk {\n            abiFilters.clear()\n            abiFilters += listOf("arm64-v8a", "armeabi-v7a")\n        }\n',
            text,
            count=1,
        )
        if "abiFilters" not in text:
            raise RuntimeError(f"Could not add abiFilters to {path}")

    # 2c. Compress native libraries inside the APK. The APK is downloaded from our
    # site (not Play's per-device delivery), so download size matters most: the ARM
    # libraries shrink from ~102 MB to ~45 MB. Android extracts only the phone's own
    # ABI at install, so space used on the phone stays about the same.
    if "useLegacyPackaging" not in text:
        text = re.sub(
            r"\nandroid\s*\{",
            "\nandroid {\n    packaging {\n        jniLibs {\n            useLegacyPackaging = true\n        }\n    }\n",
            text,
            count=1,
        )

    # 3. Inject signingConfigs + hardened release buildType
    release_block = """    signingConfigs {
        if (keystorePropertiesFile.exists()) {
            create("release") {
                keyAlias = keystoreProperties.getProperty("keyAlias")
                keyPassword = keystoreProperties.getProperty("keyPassword")
                storeFile = file(keystoreProperties.getProperty("storeFile"))
                storePassword = keystoreProperties.getProperty("storePassword")
                enableV1Signing = true
                enableV2Signing = true
                enableV3Signing = true
            }
        }
    }

    buildTypes {
        release {
            if (keystorePropertiesFile.exists()) {
                signingConfig = signingConfigs.getByName("release")
            } else if (gradle.startParameter.taskNames.any { it.contains("release", ignoreCase = true) }) {
                throw GradleException("Missing release signing credentials")
            } else {
                signingConfig = null
            }
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro"
            )
        }
    }"""

    # Replace generated buildTypes { release { ... } } block
    pattern = re.compile(
        r"[ \t]*buildTypes\s*\{\s*release\s*\{[^}]*\}\s*\}",
        re.MULTILINE | re.DOTALL,
    )
    if not pattern.search(text):
        raise RuntimeError(f"Could not find buildTypes release block in {path}")
    text = pattern.sub(release_block, text, count=1)

    path.write_text(text, encoding="utf-8")
    print(f"[configure-release] Patched {path}")


def patch_root_build_gradle(path: Path) -> None:
    text = path.read_text(encoding="utf-8")
    marker = "// fajr-tflite-jvm11-fix"
    if marker not in text:
        snippet = f"""
{marker}
subprojects {{
    if (name == "tflite_flutter") {{
        tasks.withType(org.jetbrains.kotlin.gradle.tasks.KotlinCompile::class.java).configureEach {{
            compilerOptions.jvmTarget.set(org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_11)
        }}
    }}
}}
"""
        path.write_text(text + snippet, encoding="utf-8")
        print(f"[configure-release] Appended tflite_flutter JVM_11 alignment to {path}")


def patch_gradle_properties(path: Path) -> None:
    text = path.read_text(encoding="utf-8") if path.exists() else ""
    desired = {
        "org.gradle.jvmargs": "-Xmx4G -XX:MaxMetaspaceSize=1G -XX:+HeapDumpOnOutOfMemoryError",
        "org.gradle.parallel": "true",
        "org.gradle.caching": "true",
        "kotlin.incremental": "true",
        "kotlin.jvm.target.validation.mode": "warning",
    }
    lines = text.splitlines()
    for key, val in desired.items():
        prefix = f"{key}="
        replaced = False
        for i, line in enumerate(lines):
            if line.strip().startswith(prefix):
                lines[i] = f"{key}={val}"
                replaced = True
                break
        if not replaced:
            lines.append(f"{key}={val}")
    path.write_text("\n".join(lines).strip() + "\n", encoding="utf-8")
    print(f"[configure-release] Tuned Gradle performance & caching in {path}")


def main() -> int:
    android_dir = Path("android")
    app_gradle = android_dir / "app" / "build.gradle.kts"
    root_gradle = android_dir / "build.gradle.kts"
    gradle_props = android_dir / "gradle.properties"

    if not app_gradle.exists():
        print(f"ERROR: {app_gradle} not found. Run `flutter create` first.", file=sys.stderr)
        return 1

    patch_app_build_gradle(app_gradle)
    patch_root_build_gradle(root_gradle)
    patch_gradle_properties(gradle_props)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
