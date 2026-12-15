#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
: "${JAVA_HOME:?Set JAVA_HOME to a JDK 17 installation}"
: "${ANDROID_HOME:?Set ANDROID_HOME to the Android SDK directory}"
export PATH="$JAVA_HOME/bin:$ANDROID_HOME/build-tools/${BUILD_TOOLS:-36.0.0}:$PATH"
jarfile="$ANDROID_HOME/platforms/android-36/android.jar"
keys="${AI_BELL_KEYS:-${AI_USAGE_KEYS:-$HOME/.android/ai-bell}}"
# Reuse the signing identity that shipped before the name change.
if [[ -z ${AI_BELL_KEYS:-} && -z ${AI_USAGE_KEYS:-} && -f "$HOME/.android/ai-usage/release.p12" ]]; then
  keys="$HOME/.android/ai-usage"
fi
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir -p "$work"/{src,dex,classes,res/drawable-nodpi} build
cp -R res/ "$work/res/"
cp ../cloud-sync/public/icon-192.png "$work/res/drawable-nodpi/logo.png"
cp AndroidManifest.xml "$work/"
file="AI-Bell.apk"
if [[ ${1:-} == --local ]]; then
  file=AI-Bell-local.apk
  keys="$PWD/build/local-keys"
  sed 's/usesCleartextTraffic="false"/usesCleartextTraffic="true" android:debuggable="true"/' AndroidManifest.xml > "$work/AndroidManifest.xml"
fi
aapt2 compile --dir "$work/res" -o "$work/resources.zip"
aapt2 link -I "$jarfile" --manifest "$work/AndroidManifest.xml" --java "$work/src" \
  -o "$work/unsigned.apk" "$work/resources.zip"
javac -encoding UTF-8 --release 8 -classpath "$jarfile" -d "$work/classes" \
  "$work/src/cn/growhub/aiusage/R.java" src/cn/growhub/aiusage/*.java
jar cf "$work/classes.jar" -C "$work/classes" .
d8 --release --min-api 26 --lib "$jarfile" --output "$work/dex" "$work/classes.jar"
(cd "$work/dex" && zip -q "$work/unsigned.apk" classes.dex)
zipalign -f 4 "$work/unsigned.apk" "$work/aligned.apk"
if [[ ! -e "$keys/release.p12" ]]; then
  (
    umask 077
    mkdir -p "$keys"
    openssl rand -hex 32 > "$keys/password"
    keytool -genkeypair -noprompt -alias aibell -keystore "$keys/release.p12" \
      -storetype PKCS12 -storepass:file "$keys/password" -keyalg RSA -keysize 3072 -validity 12000 -dname "CN=AI Bell"
  )
fi
apksigner sign --ks "$keys/release.p12" --ks-pass "file:$keys/password" \
  --out "$work/$file" "$work/aligned.apk"
apksigner verify --verbose "$work/$file"
zipalign -c 4 "$work/$file"
cp "$work/$file" "build/$file"
if [[ "$file" == AI-Bell.apk ]]; then
  cp "$work/$file" "../cloud-sync/public/$file"
fi
