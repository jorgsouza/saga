#!/bin/zsh
# Compila o espeak-ng 1.52.0 (mesma versão usada pelo Kokoro em Python) como
# Frameworks/ESpeakNG.xcframework (iPhone, simulador e Mac) e gera os dados de
# pronúncia em Resources/espeak-ng-data só com o português.
set -euo pipefail
ROOT="${0:A:h:h}"
SRC="$ROOT/Vendor/espeak-ng"
BUILD="$ROOT/build/espeak"
OUT="$ROOT/Packages/KokoroPT/Frameworks/ESpeakNG.xcframework"
DATA_OUT="$ROOT/Resources/espeak-ng-data"
[[ -d "$SRC" ]] || git clone --depth 1 --branch 1.52.0 https://github.com/espeak-ng/espeak-ng.git "$SRC"

# Apple não tem o <endian.h> do Linux que o espeak-ng 1.52 inclui; este supre le16toh/le32toh.
COMPAT="$BUILD/compat"
mkdir -p "$COMPAT"
cat > "$COMPAT/endian.h" <<'EOF'
#pragma once
#include <libkern/OSByteOrder.h>
#define le16toh(x) OSSwapLittleToHostInt16(x)
#define le32toh(x) OSSwapLittleToHostInt32(x)
#define htole16(x) OSSwapHostToLittleInt16(x)
#define htole32(x) OSSwapHostToLittleInt32(x)
EOF

COMMON=(-DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=OFF -DBUILD_TESTING=OFF
        -DUSE_MBROLA=OFF -DUSE_LIBSONIC=OFF -DUSE_LIBPCAUDIO=OFF -DUSE_ASYNC=OFF
        -DUSE_KLATT=OFF -DUSE_SPEECHPLAYER=OFF -DESPEAK_BUILD_MANPAGES=OFF -DCMAKE_MACOSX_BUNDLE=OFF
        "-DCMAKE_C_FLAGS=-I$COMPAT -DN_PATH_HOME=1024" -Wno-dev -Wno-deprecated)

build() {  # $1 nome  $2.. flags extras
  local name=$1; shift
  cmake -S "$SRC" -B "$BUILD/$name" "${COMMON[@]}" "$@" >/dev/null
  cmake --build "$BUILD/$name" --target espeak-ng -j 8 >/dev/null
  # junta libespeak-ng + libucd numa lib só
  libtool -static -o "$BUILD/$name/libespeakng-all.a" \
    "$BUILD/$name/src/libespeak-ng/libespeak-ng.a" "$BUILD/$name/src/ucd-tools/libucd.a" 2>/dev/null
}

echo "→ Mac (e dados de pronúncia)"
build macos -DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_OSX_DEPLOYMENT_TARGET=14.0
cmake --build "$BUILD/macos" --target data -j 8 >/dev/null
echo "→ iPhone"
build ios -DCMAKE_SYSTEM_NAME=iOS -DCMAKE_OSX_SYSROOT=iphoneos -DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_OSX_DEPLOYMENT_TARGET=17.0
echo "→ Simulador"
build sim -DCMAKE_SYSTEM_NAME=iOS -DCMAKE_OSX_SYSROOT=iphonesimulator -DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_OSX_DEPLOYMENT_TARGET=17.0

# O module map fica numa subpasta com o nome do módulo: dois xcframeworks estáticos com
# include/module.modulemap no mesmo lugar quebram o build ("Multiple commands produce").
HDR="$BUILD/headers"
rm -rf "$HDR" && mkdir -p "$HDR/CESpeakNG/espeak-ng"
cp "$SRC/src/include/espeak-ng/speak_lib.h" "$HDR/CESpeakNG/espeak-ng/"  # só a API clássica é usada
cat > "$HDR/CESpeakNG/module.modulemap" <<'EOF'
module CESpeakNG {
  header "espeak-ng/speak_lib.h"
  export *
}
EOF

rm -rf "$OUT"
xcodebuild -create-xcframework \
  -library "$BUILD/macos/libespeakng-all.a" -headers "$HDR" \
  -library "$BUILD/ios/libespeakng-all.a" -headers "$HDR" \
  -library "$BUILD/sim/libespeakng-all.a" -headers "$HDR" \
  -output "$OUT" >/dev/null

# Dados: só o necessário para pt-BR (o espeak procura por estes arquivos)
DATA_SRC="$BUILD/macos/espeak-ng-data"
rm -rf "$DATA_OUT" && mkdir -p "$DATA_OUT/lang/roa"
cp "$DATA_SRC"/{phontab,phonindex,phondata,intonations,pt_dict} "$DATA_OUT/"
cp "$DATA_SRC/lang/roa/pt-BR" "$DATA_OUT/lang/roa/"
cp "$DATA_SRC/lang/roa/pt" "$DATA_OUT/lang/roa/" 2>/dev/null || true
echo "✓ $OUT"
echo "✓ $DATA_OUT ($(du -sh "$DATA_OUT" | cut -f1))"
