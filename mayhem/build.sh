#!/usr/bin/env bash
# mayhem/build.sh — build Raze's fuzz harnesses (and the functional-test tool).
#
# Raze's CMake build produces ONE monolithic SDL/OpenGL game executable (needs SDL2, ZMusic, GPU
# backends) with no library target, so the harnesses compile the self-contained parsers straight
# from the tree with the same defines upstream's CMake uses:
#   - FileSys resource-container layer (source/common/filesystem) + the bundled lzma/miniz/bzip2
#     and utf8proc it links against  -> fuzz_resourcefile, fuzz_decompress, fs_list (oracle)
#   - Deluxe Animate ANM decoder (source/common/thirdparty/animlib.cpp) -> fuzz_anm
#   - INI/config parser (source/common/utility/configfile.cpp + zstring/utf8/stb_sprintf) -> fuzz_configfile
#   - Smacker video decoder (source/common/thirdparty/libsmackerdec, reads through the FileSys
#     layer above) -> fuzz_smacker; its objects are linked into that target only (they need Printf).
#   - KVX voxel loader (source/common/models/voxels.cpp, reads through the FileSys layer) with the
#     colour matcher it remaps through (utility/palette.cpp) -> fuzz_kvx. palette.cpp also holds the
#     palette-script readers that need the engine's FScanner/PNG code; nothing fuzz_kvx calls reaches
#     them, so those objects are built with -ffunction-sections and fuzz_kvx is linked with lld
#     --gc-sections, which drops the unreferenced functions instead of stubbing them.
# All objects go to mayhem/out/ (gitignored by mayhem/.gitignore) and are rebuilt on every run,
# so the script is idempotent and needs no network.
set -euo pipefail
[ -n "${SOURCE_DATE_EPOCH:-}" ] || unset SOURCE_DATE_EPOCH

: "${SANITIZER_FLAGS=-fsanitize=address,undefined -fno-sanitize-recover=all -fno-omit-frame-pointer}"
: "${DEBUG_FLAGS:=-g -gdwarf-3}"
: "${CC:=clang}" ; : "${CXX:=clang++}" ; : "${LIB_FUZZING_ENGINE:=-fsanitize=fuzzer}"
: "${MAYHEM_JOBS:=$(nproc)}"
: "${COVERAGE_FLAGS=}"
: "${SRC:=/mayhem}"
export SANITIZER_FLAGS DEBUG_FLAGS CC CXX LIB_FUZZING_ENGINE MAYHEM_JOBS COVERAGE_FLAGS

cd "$SRC"
S=source/common
OUT=mayhem/out
rm -rf "$OUT"
mkdir -p "$OUT/fuzz" "$OUT/test"

DEFS="-Dstricmp=strcasecmp -Dstrnicmp=strncasecmp -DZ7_PPMD_SUPPORT -DBZ_NO_STDIO -DMINIZ_NO_STDIO"
INC="-I$S/filesystem/include -I$S/filesystem/source -I$S/thirdparty -I$S/thirdparty/utf8proc \
 -I$S/utility -I$S/engine -I$S/thirdparty/stb -Ilibraries/lzma/C -Ilibraries/miniz -Ilibraries/bzip2 \
 -I$S/thirdparty/libsmackerdec/include"

FS_CXX="filesystem.cpp ancientzip.cpp file_7z.cpp file_grp.cpp file_lump.cpp file_rff.cpp file_wad.cpp
 file_zip.cpp file_pak.cpp file_whres.cpp file_ssi.cpp file_hog.cpp file_mvl.cpp file_directory.cpp
 resourcefile.cpp files.cpp files_decompress.cpp fs_findfile.cpp fs_stringpool.cpp unicode.cpp critsec.cpp"
LZMA_C="7zAlloc.c 7zArcIn.c 7zBuf.c 7zBuf2.c 7zCrc.c 7zCrcOpt.c 7zDec.c 7zFile.c 7zStream.c Alloc.c
 Bcj2.c Bcj2Enc.c Bra.c Bra86.c CpuArch.c Delta.c DllSecur.c LzFind.c LzFindMt.c LzFindOpt.c Lzma2Dec.c
 Lzma2DecMt.c Lzma2Enc.c LzmaDec.c LzmaEnc.c LzmaLib.c MtCoder.c MtDec.c Ppmd7.c Ppmd7Dec.c Ppmd7Enc.c
 Sha256.c Sha256Opt.c Sort.c SwapBytes.c Threads.c Xz.c XzCrc64.c XzCrc64Opt.c XzDec.c XzEnc.c XzIn.c"
BZ_C="blocksort.c bzlib.c compress.c crctable.c decompress.c huffman.c randtable.c"

# List of "compiler<TAB>source" lines for the shared FileSys library.
lib_sources() {
	for f in $FS_CXX; do printf 'cxx\t%s\n' "$S/filesystem/source/$f"; done
	for f in $LZMA_C; do printf 'cc\t%s\n' "libraries/lzma/C/$f"; done
	for f in $BZ_C; do printf 'cc\t%s\n' "libraries/bzip2/$f"; done
	printf 'cc\t%s\n' libraries/miniz/miniz.c "$S/thirdparty/utf8proc/utf8proc.c"
	printf 'cxx\t%s\n' "$S/thirdparty/animlib.cpp" "$S/utility/configfile.cpp" "$S/utility/zstring.cpp" "$S/utility/utf8.cpp" mayhem/harnesses/engine_alloc.cpp
	printf 'cc\t%s\n' "$S/thirdparty/stb/stb_sprintf.c"
}

# compile_lib <outdir> <flags...>: compile every library source into <outdir>/*.o (in parallel).
compile_lib() {
	local outdir=$1; shift
	export CFLAGS_ALL="$* $DEFS $INC" OUTDIR=$outdir
	lib_sources | xargs -P "$MAYHEM_JOBS" -L1 bash -c '
		set -e; kind=$0; src=$1; o="$OUTDIR/$(echo "$src" | tr / _).o"
		if [ "$kind" = cxx ]; then
			# animlib reads 16-bit fields at odd offsets of the .ANM page (GetShort/LittleShort in
			# m_swap.h): UBSan "alignment" fires on every real frame, so only that check is relaxed here.
			# FString::StrCopy (zstring.cpp) does memcpy(to, from, 0) with from == NULL when a string is
			# built from an empty buffer (FScanner::OpenMem on an empty LANGUAGE lump), so UBSan
			# "nonnull-attribute" fires on any empty text; only that check is relaxed, for zstring.cpp.
			extra=; case "$src" in *animlib.cpp) extra=-fno-sanitize=alignment;; *zstring.cpp) extra=-fno-sanitize=nonnull-attribute;; esac
			$CXX -std=c++17 -w $CFLAGS_ALL $extra -c "$src" -o "$o";
		else
			# utf8proc_decompose_custom does "buffer + wpos" with buffer == NULL on its size-query
			# pass (UBSan pointer-overflow on every name), so only that check is relaxed, for this file.
			# stb_sprintf copies 4 output bytes at a time with "*(uint32 *)bf = v" at any address (its
			# STB_SPRINTF_NOUNALIGNED switch is off in the upstream build), so UBSan "alignment" fires on
			# formatted messages (e.g. every FScanner error); only that check is relaxed, for this file.
			extra=; case "$src" in *utf8proc.c) extra=-fno-sanitize=pointer-overflow;; *stb_sprintf.c) extra=-fno-sanitize=alignment;; esac
			$CC -w $CFLAGS_ALL $extra -c "$src" -o "$o"; fi'
}

# 1) The project code, sanitized + DWARF-3 (fuzz build).
# -fsanitize=fuzzer-no-link: SanCov-instrument the project code itself (not only the harness TU).
FUZZ_FLAGS="-O1 $SANITIZER_FLAGS -fsanitize=fuzzer-no-link $DEBUG_FLAGS"
compile_lib "$OUT/fuzz" $FUZZ_FLAGS
LIBOBJS=$(ls "$OUT"/fuzz/*.o)
SMK=$S/thirdparty/libsmackerdec/src
mkdir -p "$OUT/smk"
for f in BitReader FileStream HuffmanVLC LogError SmackerDecoder; do
	# SmackerDecoder.cpp's SMK_BLK_FILL does "int mode * 0x01010101" to splat a palette index into
	# 4 bytes, a signed overflow for every fill block with colour >= 128 (both sample seeds hit it on
	# their first frame), so only that check is relaxed, for this file.
	extra=; [ "$f" = SmackerDecoder ] && extra=-fno-sanitize=signed-integer-overflow
	$CXX -std=c++17 -w $FUZZ_FLAGS $extra $DEFS $INC -c "$SMK/$f.cpp" -o "$OUT/smk/$f.o"
done
KVX_INC="$INC -I$S/models -I$S/2d -I$S/textures -I$S/rendering -I$S/rendering/hwrenderer/data -I$S/console \
 -I$S/audio/sound -I$S/scripting/core -I$S/objects"
mkdir -p "$OUT/kvx"
for f in models/voxels.cpp utility/palette.cpp utility/memarena.cpp thirdparty/superfasthash.cpp; do
	# R_LoadKVX reads every mip header with GetInt (m_swap.h: "*(const int *)" on x86), and mip
	# headers sit at arbitrary byte offsets (the loop reads one past the last mip of every real file),
	# so UBSan "alignment" fires on every valid voxel; only that check is relaxed, for voxels.cpp.
	extra=; [ "$f" = models/voxels.cpp ] && extra=-fno-sanitize=alignment
	$CXX -std=c++20 -w $FUZZ_FLAGS $extra -ffunction-sections -fdata-sections $DEFS $KVX_INC -c "$S/$f" \
		-o "$OUT/kvx/$(basename "$f" .cpp).o"
done

# String-table loader (engine/stringtable.cpp) and the script scanner it parses text LANGUAGE lumps
# with (engine/sc_man.cpp), plus the FName table and I_Error they use -> fuzz_stringtable.
# sc_man.cpp #includes the re2c-generated sc_man_scanner.h; upstream's CMake builds re2c from the
# bundled tools/re2c and runs it with exactly these options, so build.sh does the same, offline,
# into mayhem/out/ (rebuilt every run, never committed).
cmake -S tools/re2c -B "$OUT/re2c" -DCMAKE_BUILD_TYPE=Release -Wno-dev >/dev/null
make -C "$OUT/re2c" -j"$MAYHEM_JOBS" >/dev/null
mkdir -p "$OUT/gen" "$OUT/st"
"$OUT/re2c/re2c" --no-generation-date -s -o "$OUT/gen/sc_man_scanner.h" "$S/engine/sc_man_scanner.re"
ST_INC="$KVX_INC -I$OUT/gen -I$S/fonts"
for f in engine/sc_man.cpp engine/stringtable.cpp utility/name.cpp utility/engineerrors.cpp; do
	$CXX -std=c++20 -w $FUZZ_FLAGS -ffunction-sections -fdata-sections $DEFS $ST_INC -c "$S/$f" \
		-o "$OUT/st/$(basename "$f" .cpp).o"
done

# 2) Each harness twice: libFuzzer binary and standalone reproducer.
$CC $FUZZ_FLAGS -c "$STANDALONE_FUZZ_MAIN" -o "$OUT/standalone_main.o"
$CXX $FUZZ_FLAGS -c mayhem/lsan_off.cc -o "$OUT/lsan_off.o"
for h in fuzz_resourcefile fuzz_decompress fuzz_anm fuzz_configfile fuzz_smacker fuzz_kvx fuzz_stringtable; do
	extra=; std=c++17; inc=$INC
	case $h in
		fuzz_smacker) extra=$(ls "$OUT"/smk/*.o);;
		fuzz_kvx) extra="$(ls "$OUT"/kvx/*.o) -fuse-ld=lld -Wl,--gc-sections"; std=c++20; inc=$KVX_INC;;
		fuzz_stringtable) extra="$(ls "$OUT"/st/*.o) $OUT/kvx/superfasthash.o -fuse-ld=lld -Wl,--gc-sections"; std=c++20; inc=$ST_INC;;
	esac
	$CXX -std=$std $FUZZ_FLAGS $DEFS $inc -c "mayhem/harnesses/$h.cpp" -o "$OUT/$h.o"
	$CXX $FUZZ_FLAGS $LIB_FUZZING_ENGINE "$OUT/$h.o" $extra $LIBOBJS "$OUT/lsan_off.o" -lpthread -lm -o "$SRC/$h"
	$CXX $FUZZ_FLAGS "$OUT/standalone_main.o" "$OUT/$h.o" $extra $LIBOBJS "$OUT/lsan_off.o" -lpthread -lm -o "$SRC/$h-standalone"
done

# 3) Functional-test tool with NORMAL flags (no sanitizers), used by mayhem/test.sh.
compile_lib "$OUT/test" -O2 $COVERAGE_FLAGS
$CXX -std=c++17 -O2 $COVERAGE_FLAGS $DEFS $INC mayhem/harnesses/fs_list.cpp $(ls "$OUT"/test/*.o) \
	-lpthread -lm -o "$OUT/fs_list"
echo "build.sh: done"
