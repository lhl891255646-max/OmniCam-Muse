#!/usr/bin/env bash
# Linux port of tools/offline_tests/run.ps1 (plain-JVM offline tests).
# Requires a Gradle build to have run once so the DexKit AAR and kotlin-stdlib
# are present in the Gradle cache.
set -euo pipefail

PROJECT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SDK_PROP="$PROJECT/local.properties"
SDK_DIR="$(grep '^sdk.dir=' "$SDK_PROP" | head -1 | cut -d= -f2- | tr -d '\r')"
if [[ -z "$SDK_DIR" ]]; then
    echo "sdk.dir missing from local.properties" >&2
    exit 1
fi
ANDROID_JAR="$(ls -d "$SDK_DIR"/platforms/android-* 2>/dev/null | sort -V | tail -1)/android.jar"
XPOSED="$PROJECT/app/libs/api-82.jar"
OUT="$(mktemp -d)"
trap 'rm -rf "$OUT"' EXIT

# api-82.jar is compile-only stubs; the tests run against a reflection stand-in first.
javac -encoding UTF-8 -d "$OUT" -cp "$XPOSED" \
    "$PROJECT/tools/offline_tests/shim/de/robv/android/xposed/XposedHelpers.java"

SOURCES=()
while IFS= read -r f; do SOURCES+=("$f"); done < <(
    find "$PROJECT/app/src/main/java/local/jiege/hook/filters" \
          "$PROJECT/app/src/main/java/local/jiege/lut" -name '*.java' | sort)
SOURCES+=(
    "$PROJECT/app/src/main/java/local/jiege/hook/common/Log.java"
    "$PROJECT/app/src/main/java/local/jiege/hook/common/Diagnostics.java"
    "$PROJECT/app/src/main/java/local/jiege/settings/DiagnosticsContract.java"
    "$PROJECT/app/src/main/java/local/jiege/hook/common/Settings.java"
    # FilterGroupInjector reaches the camera through Symbols (DexKit-backed).
    "$PROJECT/app/src/main/java/local/jiege/hook/common/Symbols.java"
    "$PROJECT/app/src/main/java/local/jiege/hook/common/SymbolSearch.java"
    "$PROJECT/app/src/main/java/local/jiege/settings/MasterFilterContract.java"
    "$PROJECT/app/src/main/java/local/jiege/settings/MasterFilterStore.java"
    "$PROJECT/app/src/main/java/local/jiege/settings/ModuleSettings.java"
    "$PROJECT/app/src/main/java/local/jiege/settings/LaunchModes.java"
    "$PROJECT/app/src/main/java/local/jiege/settings/ModelPresets.java"
    "$PROJECT/tools/offline_tests/MasterLooksOfflineTest.java"
    "$PROJECT/app/src/main/java/local/jiege/settings/MasterLooks.java"
    "$PROJECT/tools/offline_tests/StoreOfflineTest.java"
    "$PROJECT/tools/offline_tests/FiltersOfflineTest.java"
    "$PROJECT/tools/offline_tests/LutBakerOfflineTest.java"
)

DEXKIT_AAR="$(find "$HOME/.gradle/caches/modules-2/files-2.1/org.luckypray/dexkit" \
    -name 'dexkit-*.aar' ! -name '*sources*' 2>/dev/null | sort | tail -1)"
if [[ -z "$DEXKIT_AAR" ]]; then
    echo 'DexKit AAR not in the Gradle cache (run a Gradle build once)' >&2
    exit 1
fi
tar -xf "$DEXKIT_AAR" -C "$OUT" classes.jar

KOTLIN_JAR="$(find "$HOME/.gradle/caches/modules-2/files-2.1/org.jetbrains.kotlin/kotlin-stdlib" \
    -name 'kotlin-stdlib-2*.jar' ! -name '*sources*' 2>/dev/null | head -1)"
if [[ -z "$KOTLIN_JAR" ]]; then
    echo 'kotlin-stdlib not in the Gradle cache' >&2
    exit 1
fi

CP="$OUT:$XPOSED:$OUT/classes.jar:$KOTLIN_JAR:$ANDROID_JAR"
javac -encoding UTF-8 -d "$OUT" -cp "$CP" "${SOURCES[@]}"

java '-Dfile.encoding=UTF-8' -cp "$CP" FiltersOfflineTest
java '-Dfile.encoding=UTF-8' -cp "$CP" LutBakerOfflineTest "$PROJECT"
java '-Dfile.encoding=UTF-8' -cp "$CP" StoreOfflineTest "$PROJECT"
java -cp "$OUT" MasterLooksOfflineTest
