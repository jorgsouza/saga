#!/bin/zsh
# Monta Packages/KokoroPT/Frameworks/ONNXRuntime.xcframework a partir do pacote NuGet
# oficial da Microsoft (o repositório SwiftPM do ONNX Runtime saiu do GitHub e o
# download.onnxruntime.ai está com certificado HTTPS inválido).
# O binário é o mesmo; só acrescentamos um module map para o Swift importar a API em C.
set -euo pipefail
ROOT="${0:A:h:h}"
VERSION=1.32.0
SHA256=a9150bc2992cbbb6722070da9910e1ffa989a8bfc67bdd5bb8e745ca755641db
WORK="$ROOT/build/ort"
OUT="$ROOT/Packages/KokoroPT/Frameworks/ONNXRuntime.xcframework"
PKG="$WORK/ort.nupkg"

mkdir -p "$WORK"
if [[ ! -f "$PKG" ]]; then
  curl -sSfL -o "$PKG" "https://api.nuget.org/v3-flatcontainer/microsoft.ml.onnxruntime/$VERSION/microsoft.ml.onnxruntime.$VERSION.nupkg"
fi
echo "$SHA256  $PKG" | shasum -a 256 -c - >/dev/null || { echo "SHA-256 do pacote não confere; abortando"; exit 1; }

rm -rf "$WORK/x" && mkdir -p "$WORK/x"
unzip -q -o "$PKG" runtimes/ios/native/onnxruntime.xcframework.zip -d "$WORK/x"
unzip -q -o "$WORK/x/runtimes/ios/native/onnxruntime.xcframework.zip" -d "$WORK/x"
SRC="$WORK/x/onnxruntime.xcframework"

# Subpasta com o nome do módulo (ver build-espeak.sh).
HDR="$WORK/x/headers"
mkdir -p "$HDR/ONNXRuntime"
cp "$SRC"/ios-arm64/onnxruntime.framework/Headers/*.(h|inc)(N) "$HDR/ONNXRuntime/"
[[ -f "$HDR/ONNXRuntime/onnxruntime_c_api.h" ]] || { echo "cabeçalhos do ONNX Runtime não encontrados"; exit 1; }
cat > "$HDR/ONNXRuntime/module.modulemap" <<'EOF'
module ONNXRuntime {
  header "onnxruntime_c_api.h"
  header "coreml_provider_factory.h"
  link "c++"
  link framework "Foundation"
  link framework "CoreML"
  export *
}
EOF

cp "$SRC/ios-arm64/onnxruntime.framework/onnxruntime" "$WORK/x/libort-ios.a"
cp "$SRC/ios-arm64_x86_64-simulator/onnxruntime.framework/onnxruntime" "$WORK/x/libort-sim.a"
rm -rf "$OUT"
xcodebuild -create-xcframework \
  -library "$WORK/x/libort-ios.a" -headers "$HDR" \
  -library "$WORK/x/libort-sim.a" -headers "$HDR" \
  -output "$OUT" >/dev/null
echo "✓ $OUT (ONNX Runtime $VERSION)"
