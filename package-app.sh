#!/bin/bash
# Package the patched LMMS as its own app and install it.
# Name and identifier come from LMMS_EMBED_NAME / LMMS_EMBED_ID, so the same
# script builds each branch side by side without them overwriting each other.
#
# cpack does the real work, but it fails at the very end looking for dmgbuild.
# That failure is expected and harmless here: the .app is finished and signed
# before that step runs, and we only want the app.
#
# The rest of this script fixes what macdeployqt leaves broken when LMMS is
# built with Homebrew LLVM instead of Apple Clang. Without it the app does not
# launch at all.
set -e

SRCDIR="${1:-$HOME/Downloads/lmms-src}"
# Override with LMMS_EMBED_DEST to install somewhere else, an external drive
# included. Anywhere works: the bundle carries its own libraries and does not
# care where it sits.
#
# Keep the destination in its own variable rather than inline. An apostrophe in
# the path is a syntax error inside a ${VAR:-default} expansion, even in double
# quotes, which is easy to hit on a drive named after somebody.
APP_NAME="${LMMS_EMBED_NAME:-LMMS 1.3 - Full AudioEmbed (v2)}"
# Its own identifier per build, so Launch Services lists each one separately
# instead of them fighting over the .mmpz association.
BUNDLE_ID="${LMMS_EMBED_ID:-io.lmms.embedbranch.v2}"
DEFAULT_DEST="/Applications/$APP_NAME.app"
DEST="${LMMS_EMBED_DEST:-$DEFAULT_DEST}"
LLVM=/opt/homebrew/opt/llvm/lib

case "$DEST" in
	/*.app) ;;
	*)
		echo "LMMS_EMBED_DEST must be an absolute path ending in .app." >&2
		exit 1
		;;
esac
if [ -e "$DEST" ] || [ -L "$DEST" ]; then
	echo "Destination already exists. Choose a new LMMS_EMBED_DEST." >&2
	exit 1
fi

BUILD=$(cd -- "$SRCDIR/build" && pwd -P)
DEST_PARENT=$(dirname -- "$DEST")
DEST_NAME=$(basename -- "$DEST")
STAGE_DIR=$(mktemp -d "$DEST_PARENT/.lmms-embed.XXXXXX")
trap 'rm -rf -- "$STAGE_DIR"' EXIT

LOG=$(mktemp "${TMPDIR:-/tmp}/lmms-cpack.XXXXXX")
echo "==> cpack (the dmgbuild error at the end is expected)"
cd -- "$BUILD"
cpack -B "$STAGE_DIR/cpack" > "$LOG" 2>&1 || true

STAGED=$(find "$STAGE_DIR/cpack/_CPack_Packages" -maxdepth 6 -name "LMMS.app" -print -quit 2>/dev/null || true)
if [ -z "$STAGED" ]; then
	echo "cpack produced no LMMS.app, see $LOG" >&2
	exit 1
fi
rm -f -- "$LOG"

echo "==> preparing the app for $DEST"
BUNDLE="$STAGE_DIR/$DEST_NAME"
cp -R "$STAGED" "$BUNDLE"

echo "==> renaming the bundle"
P="$BUNDLE/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Set :CFBundleName $APP_NAME" "$P"
/usr/libexec/PlistBuddy -c "Add :CFBundleDisplayName string $APP_NAME" "$P" 2>/dev/null \
	|| /usr/libexec/PlistBuddy -c "Set :CFBundleDisplayName $APP_NAME" "$P"
/usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier $BUNDLE_ID" "$P"

echo "==> bundling the LLVM runtime macdeployqt misses"
F="$BUNDLE/Contents/Frameworks"
# libc++.1.dylib finds libunwind through @loader_path/../unwind, which is correct in
# Homebrew's layout and wrong once macdeployqt moves libc++ into Frameworks. The app
# will not start without this.
# libc++abi and libunwind are both needed. Miss either one and the app does not
# start, with an error naming only the one it happened to look for first.
for lib in "$LLVM/c++/libc++abi.1.dylib" "$LLVM/unwind/libunwind.1.dylib"; do
	name=$(basename "$lib")
	cp -L "$lib" "$F/"
	chmod u+w "$F/$name"
	install_name_tool -id "@rpath/$name" "$F/$name"
	echo "   bundled $name"
done

SHARP=$(find -L /opt/homebrew/opt/webp/lib -name "libsharpyuv.0.dylib" -print -quit 2>/dev/null || true)
if [ -n "$SHARP" ]; then
	cp -L "$SHARP" "$F/"
	chmod u+w "$F/libsharpyuv.0.dylib"
	install_name_tool -id "@rpath/libsharpyuv.0.dylib" "$F/libsharpyuv.0.dylib"
fi

echo "==> pointing the app at its own libraries"
# Homebrew sits ahead of the bundle in the search order, so without this the app
# silently loads libsamplerate and friends from /opt/homebrew and only runs on a
# machine that has them.
install_name_tool -add_rpath "@executable_path/../Frameworks" "$BUNDLE/Contents/MacOS/lmms" 2>/dev/null || true
install_name_tool -delete_rpath "$LLVM/c++" "$BUNDLE/Contents/MacOS/lmms" 2>/dev/null || true
install_name_tool -delete_rpath /opt/homebrew/lib "$BUNDLE/Contents/MacOS/lmms" 2>/dev/null || true

echo "==> signing"
codesign --force --deep --sign - "$BUNDLE"
codesign --verify --deep "$BUNDLE"

echo "==> checking nothing resolves outside the bundle"
LEAKS=$(DYLD_PRINT_LIBRARIES=1 "$BUNDLE/Contents/MacOS/lmms" --version 2>&1 | grep -oE "/opt/homebrew[^ ]*" | sort -u || true)
if [ -n "$LEAKS" ]; then
	echo "STILL LOADING FROM HOMEBREW:"
	echo "$LEAKS"
else
	echo "clean, nothing loads from /opt/homebrew"
fi

# JACK is the deliberate exception. LMMS dlopens it through weakjack, so a machine
# without JACK runs fine and simply does not offer that audio backend.

"$BUNDLE/Contents/MacOS/lmms" --version 2>&1 | head -2

# Move into the parent directory so an existing bundle cannot receive a nested copy.
mv -n -- "$BUNDLE" "$DEST_PARENT/"
if [ -e "$BUNDLE" ]; then
	echo "Destination already exists. Choose a new LMMS_EMBED_DEST." >&2
	exit 1
fi
echo "==> done: $DEST"
