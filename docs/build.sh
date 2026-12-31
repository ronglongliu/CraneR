#!/bin/sh
# CraneR build example. Set SDK (iPhoneOS.sdk), TC (toolchain with bin/ld=Apple ld64, bin/ldid, bin/lipo), SRC, OUT.
set -e
SDK=${SDK:?path to iPhoneOS.sdk}
TC=${TC:?toolchain prefix}
SRC=${SRC:-./src}
OUT=${OUT:-./build}
mkdir -p "$OUT" && cd "$OUT"
for pair in "Menu ZZCraneRuleMenu" "Prefs CraneRoutePrefs"; do
  set -- $pair; src=$1; name=$2
  for arch in arm64 arm64e; do
    clang -target $arch-apple-ios15.0 -isysroot "$SDK" -fobjc-arc -O2 -c "$SRC/$src.m" -o "$name-$arch.o"
    LD_LIBRARY_PATH="$TC/lib" "$TC/bin/ld" -arch $arch -platform_version ios 15.0 15.6 -syslibroot "$SDK" -dylib \
      -install_name /var/jb/Library/MobileSubstrate/DynamicLibraries/$name.dylib \
      -o "$name-$arch.dylib" "$name-$arch.o" -lSystem -lobjc -framework Foundation -framework UIKit
    "$TC/bin/ldid" -S "$name-$arch.dylib"
  done
  "$TC/bin/lipo" -create "$name-arm64.dylib" "$name-arm64e.dylib" -output "$name.dylib"
done
echo "built fat dylibs in $OUT; package with dpkg-deb, plist 644, dirs 755"
