#!/bin/sh
set -eu

# Xcode collects every target's XCFramework provenance receipt into the archive's
# flat Signatures directory. MapLibreReactNative keeps the canonical receipt;
# this pod links the same SPM binary and must not publish a second copy.
# This does not alter the XCFramework, its code signature, or verification.
[ "${ACTION:-}" = "install" ] || exit 0
case "${CONFIGURATION_BUILD_DIR:-}" in
  */BendboundCarPlay) rm -f -- "$CONFIGURATION_BUILD_DIR/MapLibre.xcframework-ios.signature" ;;
  *) echo 'Unexpected CarPlay build directory; refusing signature deduplication.' >&2; exit 1 ;;
esac
