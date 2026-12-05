#!/bin/bash
# LSP Module Template —— 手工打包（CI 里执行，本机不需要 Android SDK）
# 构建：aapt / d8 / zipalign / apksigner 直接出包（不依赖 Gradle）
# 依赖：JDK、Android SDK（cmdline-tools 的 r8.jar 或 build-tools 的 d8.jar，
#       platforms/android-XX/android.jar），aapt / zipalign / apksigner / zip / unzip
#
# 用法：
#   ./build.sh                 出包 -> lsp-module-template-<versionName>.apk
#   ./build.sh --keystore-only 只生成签名密钥（CI 预热缓存用），不编译
set -e
cd "$(dirname "$0")"

# 一次性签名密钥：公开模板用固定口令（不是敏感信息）；CI 首次生成后由 actions/cache 复用，
# 保证多次构建同一签名，pm install -r 不会因签名变化失败。
KS="$PWD/lspmodule.keystore"
KS_ALIAS=lspmodule
KS_PASS=lspmodule

make_keystore() {
  if [ -f "$KS" ]; then
    echo "keystore reused: $KS"
    return 0
  fi
  keytool -genkeypair -keystore "$KS" -alias "$KS_ALIAS" -keyalg RSA -keysize 2048 \
    -validity 10000 -storepass "$KS_PASS" -keypass "$KS_PASS" \
    -dname "CN=lsp-module-template, O=Example, C=CN" >/dev/null 2>&1
  echo "keystore created: $KS"
}

if [ "${1:-}" = "--keystore-only" ]; then
  make_keystore
  exit 0
fi

SDK="${ANDROID_SDK_ROOT:-${ANDROID_HOME:-$HOME/android-sdk/sdk}}"
BT="$(ls -d "$SDK"/build-tools/* 2>/dev/null | sort -V | tail -1 || true)"

pick() {
  local name="$1" cand
  shift
  if command -v "$name" >/dev/null 2>&1; then
    command -v "$name"
    return 0
  fi
  for cand in "$@"; do
    [ -x "$cand" ] && echo "$cand" && return 0
  done
  return 1
}

AAPT="$(pick aapt "$BT/aapt" || true)"
ZIPALIGN="$(pick zipalign "$BT/zipalign" || true)"
APKSIGNER="$(pick apksigner "$BT/apksigner" || true)"
[ -n "$AAPT" ] || { echo "aapt 未找到"; exit 1; }
[ -n "$ZIPALIGN" ] || { echo "zipalign 未找到"; exit 1; }
[ -n "$APKSIGNER" ] || { echo "apksigner 未找到"; exit 1; }

rm -rf build
mkdir -p build/classes build/dex build/pkg build/jarcheck

VER="$(sed -n 's/.*android:versionName="\([^"]*\)".*/\1/p' AndroidManifest.xml | head -1)"
[ -n "$VER" ] || { echo "读不到 versionName"; exit 1; }
OUT="lsp-module-template-${VER}.apk"

# android.jar 冒烟验证：必须是 aapt 真能解析的完整 platform，避免拿到残缺 jar 白跑
cat > build/jarcheck/AndroidManifest.xml <<'XML'
<?xml version="1.0" encoding="utf-8"?>
<manifest xmlns:android="http://schemas.android.com/apk/res/android" package="smoke.test">
    <uses-sdk android:minSdkVersion="24" android:targetSdkVersion="34" />
</manifest>
XML

jar_ok() {
  local jar="$1" size
  [ -f "$jar" ] || return 1
  size="$(stat -c%s "$jar" 2>/dev/null || echo 0)"
  [ "$size" -ge 20000000 ] || return 1
  "$AAPT" package -f -M build/jarcheck/AndroidManifest.xml -I "$jar" -F build/jarcheck/smoke.apk >/dev/null 2>&1
}

JAR=""
for cand in $(ls "$SDK"/platforms/*/android.jar 2>/dev/null | sort -V -r); do
  if jar_ok "$cand"; then JAR="$cand"; break; fi
  echo "跳过不可用的 android.jar: $cand" >&2
done
[ -n "$JAR" ] || { echo "没有可用的 android.jar"; exit 1; }

# d8 三种来源，按可用性依次退化：PATH 里的 d8 -> build-tools/d8 -> cmdline-tools 的 r8.jar
R8="$(ls "$SDK"/cmdline-tools/*/lib/r8.jar 2>/dev/null | sort -V | tail -1 || true)"
if command -v d8 >/dev/null 2>&1; then
  D8_CMD=(d8)
elif [ -n "$BT" ] && [ -x "$BT/d8" ]; then
  D8_CMD=("$BT/d8")
elif [ -n "$R8" ]; then
  D8_CMD=(java -cp "$R8" com.android.tools.r8.D8)
elif [ -n "$BT" ] && [ -f "$BT/lib/d8.jar" ]; then
  D8_CMD=(java -cp "$BT/lib/d8.jar" com.android.tools.r8.D8)
else
  echo "d8/r8.jar 未找到"; exit 1
fi

echo "android.jar=$JAR"
echo "aapt=$AAPT"

# 1. 编译（libxposed API 102 只是编译期依赖，运行期由框架提供）
API_JAR="libs/libxposed-api-102.jar"
[ -f "$API_JAR" ] || { echo "缺少 $API_JAR"; exit 1; }
javac --release 8 -nowarn -d build/classes -cp "$API_JAR:$JAR" $(find src -name '*.java')

# 2. dex
"${D8_CMD[@]}" --min-api 31 --release --lib "$JAR" --lib "$API_JAR" \
    --output build/dex $(find build/classes -name '*.class')

# 3. 清单/资源（label/description 在 res/values/strings.xml，故带 -S res）
"$AAPT" package -f -M AndroidManifest.xml -S res -I "$JAR" -F build/base.apk

# 4. 合入 dex + Xposed 元数据
cp build/dex/classes.dex build/pkg/
cp -r module/META-INF build/pkg/
( cd build/pkg && zip -q -X -r ../base.apk classes.dex META-INF )
unzip -l build/base.apk | grep -q 'classes.dex' || { echo "缺 classes.dex"; exit 1; }

# 5. 对齐 + 签名
"$ZIPALIGN" -f -p 4 build/base.apk build/aligned.apk
make_keystore
"$APKSIGNER" sign --ks "$KS" --ks-pass "pass:$KS_PASS" --key-pass "pass:$KS_PASS" \
    --v1-signing-enabled true --v2-signing-enabled true \
    --out "$OUT" build/aligned.apk
"$APKSIGNER" verify --print-certs "$OUT" | head -3

# 6. 产物自检：Xposed 三件套必须在 META-INF/xposed/ 下
for f in scope.list java_init.list module.prop; do
  unzip -l "$OUT" | grep -q "META-INF/xposed/$f" || { echo "META-INF/xposed/$f 不在 APK 内"; exit 1; }
done
ls -l "$OUT"
echo BUILD_OK