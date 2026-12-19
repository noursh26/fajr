#!/usr/bin/env python3
"""Configure Flutter-generated Android Gradle files for signed Release APK builds.

Runs cleanly after `flutter create . --platforms=android --org app.fajr --no-overwrite`
so CI builds produce a properly signed, R8-shrunk, upgradeable Release APK without
fragile sed patches.
"""

from pathlib import Path
import json
import shutil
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


def configure_android_libraries(settings: Path) -> None:
    """Build the locked plugin sources with AGP 9, without editing the shared pub cache.

    BLE still uses the old Kotlin plugin. ONNX and WorkManager support AGP 9
    but also contain a legacy KGP branch. Flutter scans the entire build file.
    Keep the upstream dependency declarations and manifest selection intact.
    """
    metadata = json.loads(Path(".flutter-plugins-dependencies").read_text(encoding="utf-8"))
    plugins = {item["name"]: Path(item["path"]) for item in metadata["plugins"]["android"]}
    names = ("ble_peripheral", "flutter_onnxruntime", "workmanager_android")
    for name in names:
        source = plugins[name] / "android"
        script = (source / "build.gradle").read_text(encoding="utf-8")
        if name == "ble_peripheral":
            script = script.replace("apply plugin: 'kotlin-android'", "")
            script = re.sub(r"    kotlinOptions \{[^}]*\}", "", script)
            script = script.replace("JavaVersion.VERSION_1_8", "JavaVersion.VERSION_17")
        else:
            script, count = re.subn(r"(?ms)^if \(!builtInKotlin\) \{.*?^\}", "", script)
            if count != 1:
                raise RuntimeError(f"Review built-in Kotlin support in {name} after its upgrade")

        # AGP 9 discovers src/main/kotlin without extra Java source directories.
        script = re.sub(r"(?m)^\s*(main|test)\.java\.srcDirs \+= .*$", "", script)
        script = re.sub(r"(?m)^\s*classpath.*kotlin-gradle-plugin.*$", "", script)
        target = Path(".dart_tool/fajr-android") / name
        target.mkdir(parents=True, exist_ok=True)
        if (target / "src").exists():
            shutil.rmtree(target / "src")
        shutil.copytree(source / "src", target / "src")
        (target / "build.gradle").write_text(script, encoding="utf-8")

    content = settings.read_text(encoding="utf-8")
    marker = "// Fajr AGP 9 plugin modules"
    content = content.split(marker)[0].rstrip() + "\n\n" + marker + "\n"
    for name in names:
        content += f'project(":{name}").projectDir = file("../.dart_tool/fajr-android/{name}")\n'
    settings.write_text(content, encoding="utf-8")


def patch_gradle_properties(path: Path) -> None:
    text = path.read_text(encoding="utf-8") if path.exists() else ""
    desired = {
        "org.gradle.jvmargs": "-Xmx4G -XX:MaxMetaspaceSize=1G -XX:+HeapDumpOnOutOfMemoryError",
        "org.gradle.parallel": "true",
        "org.gradle.caching": "true",
        "kotlin.incremental": "true",
        "android.builtInKotlin": "true",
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
    settings = android_dir / "settings.gradle.kts"
    gradle_props = android_dir / "gradle.properties"

    if not app_gradle.exists():
        print(f"ERROR: {app_gradle} not found. Run `flutter create` first.", file=sys.stderr)
        return 1

    patch_app_build_gradle(app_gradle)
    configure_android_libraries(settings)
    patch_gradle_properties(gradle_props)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
