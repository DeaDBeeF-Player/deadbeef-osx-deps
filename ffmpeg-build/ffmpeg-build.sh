#!/bin/bash
# Builds the FFmpeg libraries in ../ffmpeg (universal, only what the ffmpeg plugin needs). Needs macOS with Xcode.
#
#     ./ffmpeg-build.sh [FOLDER]
#
# FFmpeg is downloaded, built in FOLDER (default: a new temporary one), and ../ffmpeg is replaced. An archive of this
# version which is in FOLDER already is used without a download.
#
# To update: change VERSION and SHA256. The signature of an archive is next to it (.asc), its key is
# https://ffmpeg.org/ffmpeg-devel.asc. When the numbers in the names of the libraries change, change them in
# osx/deadbeef.xcodeproj/project.pbxproj of the player too.
set -euo pipefail

VERSION=9.1
SHA256=1a4d394ae63d190a526cd052eb4415c156b5c5e2df37efab41a7de0b8fde2433

LIBS="avcodec avformat avutil"
ARCHS="arm64 x86_64"
# The oldest macOS. Before 10.15 the linker of Xcode 27 adds Swift libraries which aren't in the system.
MIN_MACOS=11.0

OPTIONS=(
    --enable-shared --disable-static --enable-pic --enable-gpl --disable-doc --disable-ffplay
    --disable-ffprobe --disable-avdevice --disable-ffmpeg --disable-videotoolbox --disable-demuxers
    --disable-decoders --disable-parsers --disable-swresample --disable-avfilter --disable-swscale
    --enable-network --disable-swscale-alpha --disable-vdpau --disable-dxva2 --enable-hwaccels
    --disable-encoders --disable-muxers --disable-indevs --disable-outdevs --disable-devices --disable-filters
    --disable-xlib --disable-libxcb --disable-libxcb-shm --disable-libxcb-xfixes --disable-libxcb-shape
    --disable-bsfs --disable-bzlib --disable-protocols --disable-decoder=libopus --disable-libopus
    --enable-parser=ac3 --enable-demuxer=ac3 --enable-decoder=ac3 --enable-demuxer=eac3 --enable-decoder=eac3
    --enable-decoder=wmapro --enable-decoder=wmav1 --enable-decoder=wmav2 --enable-decoder=wmavoice
    --enable-decoder=flac --disable-decoder=amrnb --enable-demuxer=asf --enable-demuxer=mov
    --enable-demuxer=oma --disable-demuxer=amr --enable-demuxer=ogg --enable-demuxer=tak --enable-decoder=tak
    --enable-demuxer=hls --enable-demuxer=mpegts --enable-demuxer=flac --enable-decoder=dsd_lsbf
    --enable-decoder=dsd_lsbf_planar --enable-decoder=dsd_msbf --enable-decoder=dsd_msbf_planar
    --enable-decoder=aac --enable-demuxer=dsf --enable-demuxer=iff --disable-libopencore-amrnb
    --disable-libopencore-amrwb --disable-version3 --disable-mmx --disable-x86asm --disable-inline-asm
    --disable-asm --enable-protocol=file --enable-protocol=http --enable-protocol=https --enable-audiotoolbox
)

HERE=$(cd "$(dirname "$0")" && pwd)
if [ $# -gt 0 ]; then
    mkdir -p "$1"
    WORK=$(cd "$1" && pwd)
else
    WORK=$(mktemp -d)
fi
cd "$WORK"

ARCHIVE=ffmpeg-$VERSION.tar.xz
if [ ! -f "$ARCHIVE" ]; then
    echo "Downloading $ARCHIVE ..."
    curl -fL --retry 3 -o "$ARCHIVE.part" "https://ffmpeg.org/releases/$ARCHIVE"
    mv "$ARCHIVE.part" "$ARCHIVE"
fi
echo "$SHA256  $ARCHIVE" | shasum -a 256 -c -

rm -rf "ffmpeg-$VERSION" build-* inst universal
tar xf "$ARCHIVE"

SDK=$(xcrun --sdk macosx --show-sdk-path)
for arch in $ARCHS; do
    flags="-arch $arch -isysroot $SDK -mmacosx-version-min=$MIN_MACOS"
    echo "Building for $arch ..."
    mkdir "build-$arch"
    # The libraries get their final paths from the linker. They find each other with the rpath: all are in PlugIns.
    # The prefix is only a name, DESTDIR below is where they go: no path of this computer gets into them.
    (cd "build-$arch" && "../ffmpeg-$VERSION/configure" \
        --cc="clang -arch $arch" --cxx="clang++ -arch $arch" --arch="$arch" \
        --enable-cross-compile --target-os=darwin \
        --extra-cflags="-fPIC $flags" \
        --extra-ldflags="$flags -Wl,-rpath,@executable_path/../PlugIns" \
        --prefix=/ffmpeg --install-name-dir=@rpath \
        "${OPTIONS[@]}" && make -j"$(sysctl -n hw.ncpu)" && make install DESTDIR="$WORK/inst/$arch") \
        > "build-$arch.log" 2>&1 || { tail -n 30 "build-$arch.log"; echo "failed, see $WORK/build-$arch.log"; exit 1; }
done

mkdir -p universal/lib
cp -R inst/arm64/ffmpeg/include universal/
for lib in $LIBS; do
    # also the links are saved as files, as the Xcode project expects them
    for path in inst/arm64/ffmpeg/lib/lib$lib.*dylib; do
        name=$(basename "$path")
        lipo -create -output "universal/lib/$name" "$path" "inst/x86_64/ffmpeg/lib/$name"
        [ "$(lipo -archs "universal/lib/$name" | wc -w)" -eq 2 ] || { echo "$name isn't universal"; exit 1; }
        codesign --force --sign - "universal/lib/$name" # the installation removes the signature of the linker
    done
done

echo "Checking the paths in the libraries ..."
for path in universal/lib/*.dylib; do
    for used in $(otool -arch all -L "$path" | awk '/^\t/ { print $1 }'); do
        case "$used" in
            @rpath/*) [ -f "universal/lib/${used#@rpath/}" ] || { echo "$path needs $used, which is missing"; exit 1; } ;;
            /usr/lib/*|/System/*) ;;
            *) echo "$path has the path $used"; exit 1 ;;
        esac
    done
done

rm -rf "$HERE/../ffmpeg"
cp -R universal "$HERE/../ffmpeg"
echo "FFmpeg $VERSION is in $(cd "$HERE/../ffmpeg" && pwd):"
ls "$HERE/../ffmpeg/lib"
if [ $# -eq 0 ]; then
    rm -rf "$WORK"
fi
