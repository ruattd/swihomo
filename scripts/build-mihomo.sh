#!/usr/bin/env bash
# Compiles the mihomo core for all Apple targets and assembles MihomoCore.xcframework.
# Requires Go 1.26.8 on PATH (CI provides it via actions/setup-go).
# On Linux, cross-compiles with LLVM (clang, ld64.lld, llvm-ar) against an extracted
# Xcode bundle (SWIHOMO_XCODE_ROOT) and runs xcodebuild -create-xcframework via iDroid.
set -euo pipefail

# Xcode's GUI runs build phases with a minimal PATH; pick up common Go installs.
export PATH="$PATH:/opt/homebrew/bin:/usr/local/bin"
command -v go >/dev/null 2>&1 || {
    printf 'error: Go toolchain not found on PATH; install Go or set SWIHOMO_SKIP_MIHOMO_BUILD=1.\n' >&2
    exit 1
}

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CORE_ROOT="$ROOT/Vendor/mihomo"
BUILD_ROOT="$CORE_ROOT/.build-mihomo"
OUTPUT="$ROOT/Vendor/MihomoCore.xcframework"
IOS_MINIMUM=17.0
MACOS_MINIMUM=14.0
HOST_OS="$(uname -s)"

find_llvm_tool() {
    local base="$1"
    local ver
    local cand
    for ver in 21 20 19 18 17; do
        if cand="$(command -v "${base}-${ver}" 2>/dev/null)"; then
            printf '%s\n' "$cand"
            return 0
        fi
        cand="/usr/lib/llvm-${ver}/bin/${base}"
        if [[ -x "$cand" ]]; then
            printf '%s\n' "$cand"
            return 0
        fi
    done
    if cand="$(command -v "$base" 2>/dev/null)"; then
        printf '%s\n' "$cand"
        return 0
    fi
    return 1
}

resolve_sdk_path() {
    local platform_dir="$1"
    local base_name="$2"
    local sdks_dir="$SWIHOMO_XCODE_ROOT/Contents/Developer/Platforms/${platform_dir}/Developer/SDKs"
    local candidate="$sdks_dir/${base_name}.sdk"
    local target
    local resolved

    if [[ ! -d "$sdks_dir" ]]; then
        printf 'error: SDK directory not found: %s\n' "$sdks_dir" >&2
        exit 1
    fi

    if [[ -L "$candidate" ]]; then
        target="$(readlink "$candidate")"
        if [[ "$target" != /* ]]; then
            resolved="$sdks_dir/$target"
        else
            resolved="$sdks_dir/$(basename "$target")"
        fi
        if [[ -d "$resolved" ]]; then
            (cd "$resolved" && pwd)
            return 0
        fi
    elif [[ -d "$candidate" ]]; then
        (cd "$candidate" && pwd)
        return 0
    fi

    for resolved in "$sdks_dir/${base_name}"*.sdk; do
        if [[ -d "$resolved" && ! -L "$resolved" ]]; then
            (cd "$resolved" && pwd)
            return 0
        fi
    done

    printf 'error: unable to resolve %s.sdk in %s\n' "$base_name" "$sdks_dir" >&2
    exit 1
}

read_sdk_version() {
    local sdk_path="$1"
    local fallback="$2"
    local ver=""

    if [[ -f "$sdk_path/SDKSettings.json" ]]; then
        ver="$(python3 - "$sdk_path/SDKSettings.json" <<'PY'
import json, sys
with open(sys.argv[1], "r", encoding="utf-8") as fh:
    doc = json.load(fh)
value = doc.get("Version", "")
if isinstance(value, str):
    print(value.strip())
PY
)"
    fi
    if [[ -z "$ver" ]]; then
        ver="$(basename "$sdk_path" | sed -nE 's/^[^0-9]*([0-9]+(\.[0-9]+)*)\.sdk$/\1/p')"
    fi
    if [[ -z "$ver" ]]; then
        ver="$fallback"
    fi
    printf '%s\n' "$ver"
}

find_clang_rt() {
    local rt_name="$1"
    local candidate
    for candidate in "$SWIHOMO_XCODE_ROOT"/Contents/Developer/Toolchains/XcodeDefault.xctoolchain/usr/lib/clang/*/lib/darwin/"$rt_name"; do
        if [[ -f "$candidate" ]]; then
            printf '%s\n' "$candidate"
            return 0
        fi
    done
    printf '\n'
}

setup_linux_toolchain() {
    : "${SWIHOMO_XCODE_ROOT:?error: SWIHOMO_XCODE_ROOT is required when building MihomoCore on Linux.}"
    : "${SWIHOMO_XCODEBUILD_RUNNER:?error: SWIHOMO_XCODEBUILD_RUNNER is required when building MihomoCore on Linux.}"
    : "${SWIHOMO_IDROID_ROOT:?error: SWIHOMO_IDROID_ROOT is required when building MihomoCore on Linux.}"
    : "${SWIHOMO_IDROID_IKERNEL:?error: SWIHOMO_IDROID_IKERNEL is required when building MihomoCore on Linux.}"

    [[ -d "$SWIHOMO_XCODE_ROOT/Contents/Developer/Platforms" ]] || {
        printf 'error: SWIHOMO_XCODE_ROOT does not contain Contents/Developer/Platforms: %s\n' "$SWIHOMO_XCODE_ROOT" >&2
        exit 1
    }
    [[ -x "$SWIHOMO_XCODEBUILD_RUNNER" ]] || {
        printf 'error: SWIHOMO_XCODEBUILD_RUNNER is not executable: %s\n' "$SWIHOMO_XCODEBUILD_RUNNER" >&2
        exit 1
    }
    [[ -d "$SWIHOMO_IDROID_ROOT" ]] || {
        printf 'error: SWIHOMO_IDROID_ROOT directory not found: %s\n' "$SWIHOMO_IDROID_ROOT" >&2
        exit 1
    }
    [[ -x "$SWIHOMO_IDROID_IKERNEL" ]] || {
        printf 'error: SWIHOMO_IDROID_IKERNEL is not executable: %s\n' "$SWIHOMO_IDROID_IKERNEL" >&2
        exit 1
    }

    command -v python3 >/dev/null 2>&1 || {
        printf 'error: python3 is required when building MihomoCore on Linux.\n' >&2
        exit 1
    }
    CLANG_BIN="$(find_llvm_tool clang)" || {
        printf 'error: clang not found; install clang, lld, and llvm.\n' >&2
        exit 1
    }
    LD64_LLD_BIN="$(find_llvm_tool ld64.lld)" || {
        printf 'error: ld64.lld not found; install lld.\n' >&2
        exit 1
    }
    LLVM_AR_BIN="$(find_llvm_tool llvm-ar)" || {
        printf 'error: llvm-ar not found; install llvm.\n' >&2
        exit 1
    }

    WRAPPER_DIR="$(mktemp -d)"
    trap 'rm -rf -- "$WRAPPER_DIR"' EXIT

    DARWIN_AR="$WRAPPER_DIR/darwin-ar"
    cat > "$DARWIN_AR" <<EOF
#!/usr/bin/env bash
set -euo pipefail
exec $(printf '%q' "$LLVM_AR_BIN") --format=darwin "\$@"
EOF
    chmod 0755 "$DARWIN_AR"

    LD64_WRAP_PY="$WRAPPER_DIR/ld64-wrap.py"
    cat > "$LD64_WRAP_PY" <<'PY'
#!/usr/bin/env python3
"""Translate Apple ld64 invocations from clang/cgo into ld64.lld arguments."""

from __future__ import annotations

import os
import shlex
import sys
from pathlib import Path

DROP_SOLO_FLAGS = {
    "-ld_classic",
    "-ld_new",
    "-no_uuid",
    "-no_adhoc_codesign",
}

DROP_PAIR_FLAGS = {
    "-object_path_lto",
    "-cache_path_lto",
    "-prune_interval_lto",
    "-prune_after_lto",
    "-max_relative_cache_size_lto",
}

LEGACY_MIN_FLAGS = {
    "-macosx_version_min",
    "-macos_version_min",
    "-iphoneos_version_min",
    "-ios_simulator_version_min",
}


def expand_response_files(args: list[str]) -> list[str]:
    expanded: list[str] = []
    for arg in args:
        if arg.startswith("@") and len(arg) > 1 and Path(arg[1:]).is_file():
            content = Path(arg[1:]).read_text(encoding="utf-8", errors="replace")
            expanded.extend(shlex.split(content))
        else:
            expanded.append(arg)
    return expanded


def translate_args(
    raw_args: list[str],
    *,
    arch: str,
    platform_name: str,
    sdk_path: str,
    sdk_version: str,
    min_version: str,
    clang_rt_path: str = "",
) -> list[str]:
    args = expand_response_files(raw_args)
    out: list[str] = []
    has_arch = False
    has_syslibroot = False
    has_platform_version = False
    has_clang_rt = False
    is_relocatable = False
    min_ver_override: str | None = None

    i = 0
    while i < len(args):
        tok = args[i]
        if tok in DROP_SOLO_FLAGS:
            i += 1
            continue
        if tok in DROP_PAIR_FLAGS:
            i += 2
            continue
        if tok == "-r":
            is_relocatable = True
            out.append(tok)
            i += 1
            continue
        if tok == "-arch" and i + 1 < len(args):
            has_arch = True
            out.extend([tok, args[i + 1]])
            i += 2
            continue
        if tok == "-syslibroot" and i + 1 < len(args):
            has_syslibroot = True
            out.extend([tok, args[i + 1]])
            i += 2
            continue
        if tok == "-platform_version" and i + 3 < len(args):
            has_platform_version = True
            out.extend(args[i : i + 4])
            i += 4
            continue
        if tok in LEGACY_MIN_FLAGS and i + 1 < len(args):
            min_ver_override = args[i + 1]
            i += 2
            continue
        if "=" in tok and tok.split("=", 1)[0] in LEGACY_MIN_FLAGS:
            min_ver_override = tok.split("=", 1)[1]
            i += 1
            continue
        if "libclang_rt." in tok and tok.endswith(".a"):
            if not Path(tok).is_file():
                i += 1
                continue
            has_clang_rt = True
        out.append(tok)
        i += 1

    prefix: list[str] = []
    if not has_arch:
        prefix.extend(["-arch", arch])
    if not has_syslibroot and sdk_path:
        prefix.extend(["-syslibroot", sdk_path])
    if not has_platform_version:
        min_v = min_ver_override or min_version
        prefix.extend(["-platform_version", platform_name, min_v, sdk_version])

    final = prefix + out
    if (
        not is_relocatable
        and clang_rt_path
        and not has_clang_rt
        and Path(clang_rt_path).is_file()
    ):
        final.append(clang_rt_path)
    return final


def main() -> None:
    ld64_lld_bin = os.environ["LD64_LLD_BIN"]
    final_args = translate_args(
        sys.argv[1:],
        arch=os.environ.get("TARGET_ARCH", "arm64"),
        platform_name=os.environ["TARGET_PLATFORM"],
        sdk_path=os.environ.get("TARGET_SDK_PATH", ""),
        sdk_version=os.environ["TARGET_SDK_VERSION"],
        min_version=os.environ["TARGET_MIN_VERSION"],
        clang_rt_path=os.environ.get("TARGET_CLANG_RT", ""),
    )
    os.execv(ld64_lld_bin, [ld64_lld_bin, *final_args])


if __name__ == "__main__":
    main()
PY
    chmod 0755 "$LD64_WRAP_PY"
}

build_archive() {
    local name="$1"
    local sdk="$2"
    local goos="$3"
    local goarch="$4"
    local target="$5"
    local minimum_flag="$6"
    local output_dir="$BUILD_ROOT/$name"
    local sdk_root
    local compiler

    mkdir -p "$output_dir"

    if [[ "$HOST_OS" == "Linux" ]]; then
        local platform_dir
        local sdk_base
        local ld_platform
        local min_version
        local rt_name
        local sdk_version
        local clang_rt
        local ld_wrap
        local cc_wrap

        case "$sdk" in
            iphoneos)
                platform_dir="iPhoneOS.platform"
                sdk_base="iPhoneOS"
                ld_platform="ios"
                min_version="$IOS_MINIMUM"
                rt_name="libclang_rt.ios.a"
                ;;
            iphonesimulator)
                platform_dir="iPhoneSimulator.platform"
                sdk_base="iPhoneSimulator"
                ld_platform="ios-simulator"
                min_version="$IOS_MINIMUM"
                rt_name="libclang_rt.iossim.a"
                ;;
            macosx)
                platform_dir="MacOSX.platform"
                sdk_base="MacOSX"
                ld_platform="macos"
                min_version="$MACOS_MINIMUM"
                rt_name="libclang_rt.osx.a"
                ;;
            *)
                printf 'error: unsupported SDK: %s\n' "$sdk" >&2
                exit 1
                ;;
        esac

        sdk_root="$(resolve_sdk_path "$platform_dir" "$sdk_base")"
        sdk_version="$(read_sdk_version "$sdk_root" "$min_version")"
        clang_rt="$(find_clang_rt "$rt_name")"

        ld_wrap="$WRAPPER_DIR/ld-wrap-${name}.sh"
        cat > "$ld_wrap" <<EOF
#!/usr/bin/env bash
set -euo pipefail
export LD64_LLD_BIN=$(printf '%q' "$LD64_LLD_BIN")
export TARGET_ARCH=$(printf '%q' "$goarch")
export TARGET_PLATFORM=$(printf '%q' "$ld_platform")
export TARGET_MIN_VERSION=$(printf '%q' "$min_version")
export TARGET_SDK_PATH=$(printf '%q' "$sdk_root")
export TARGET_SDK_VERSION=$(printf '%q' "$sdk_version")
export TARGET_CLANG_RT=$(printf '%q' "$clang_rt")
exec $(printf '%q' "$LD64_WRAP_PY") "\$@"
EOF
        chmod 0755 "$ld_wrap"

        cc_wrap="$WRAPPER_DIR/cc-wrap-${name}.sh"
        cat > "$cc_wrap" <<EOF
#!/usr/bin/env bash
set -euo pipefail
exec $(printf '%q' "$CLANG_BIN") \\
    -target $(printf '%q' "$target") \\
    -isysroot $(printf '%q' "$sdk_root") \\
    -fuse-ld=$(printf '%q' "$ld_wrap") \\
    -Qunused-arguments \\
    "\$@"
EOF
        chmod 0755 "$cc_wrap"

        (
            cd "$CORE_ROOT"
            GOOS="$goos" \
            GOARCH="$goarch" \
            CGO_ENABLED=1 \
            CC="$cc_wrap" \
            AR="$DARWIN_AR" \
            CGO_CFLAGS="-isysroot $sdk_root $minimum_flag -target $target" \
            CGO_LDFLAGS="-isysroot $sdk_root $minimum_flag -target $target" \
            go build -tags "with_gvisor" -buildmode=c-archive \
                -ldflags="-extar=$DARWIN_AR" \
                -o "$output_dir/libswihomo_core.a" ./bridge
        )
        return
    fi

    sdk_root="$(xcrun --sdk "$sdk" --show-sdk-path)"
    compiler="$(xcrun --sdk "$sdk" --find clang)"

    (
        cd "$CORE_ROOT"
        GOOS="$goos" \
        GOARCH="$goarch" \
        CGO_ENABLED=1 \
        CC="$compiler" \
        CGO_CFLAGS="-isysroot $sdk_root $minimum_flag -target $target" \
        CGO_LDFLAGS="-isysroot $sdk_root $minimum_flag -target $target" \
        go build -tags "with_gvisor" -buildmode=c-archive \
            -o "$output_dir/libswihomo_core.a" ./bridge
    )
}

case "$HOST_OS" in
    Darwin)
        ;;
    Linux)
        setup_linux_toolchain
        ;;
    *)
        printf 'error: unsupported host OS for build-mihomo.sh: %s\n' "$HOST_OS" >&2
        exit 1
        ;;
esac

build_archive "ios-arm64" "iphoneos" "ios" "arm64" "arm64-apple-ios$IOS_MINIMUM" "-miphoneos-version-min=$IOS_MINIMUM"
build_archive "ios-simulator-arm64" "iphonesimulator" "ios" "arm64" "arm64-apple-ios$IOS_MINIMUM-simulator" "-mios-simulator-version-min=$IOS_MINIMUM"
build_archive "macos-arm64" "macosx" "darwin" "arm64" "arm64-apple-macos$MACOS_MINIMUM" "-mmacosx-version-min=$MACOS_MINIMUM"

mkdir -p "$BUILD_ROOT/headers"
cp "$BUILD_ROOT/ios-arm64/libswihomo_core.h" "$BUILD_ROOT/headers/swihomo_core.h"

rm -rf "$OUTPUT"
if [[ "$HOST_OS" == "Linux" ]]; then
    guest_ws="${SWIHOMO_GUEST_WORKSPACE:-/work/workspace}"
    guest_build="$guest_ws/Vendor/mihomo/.build-mihomo"
    guest_output="$guest_ws/Vendor/MihomoCore.xcframework"
    guest_cmd="xcodebuild -create-xcframework"
    guest_cmd+=" -library $(printf '%q' "$guest_build/ios-arm64/libswihomo_core.a") -headers $(printf '%q' "$guest_build/headers")"
    guest_cmd+=" -library $(printf '%q' "$guest_build/ios-simulator-arm64/libswihomo_core.a") -headers $(printf '%q' "$guest_build/headers")"
    guest_cmd+=" -library $(printf '%q' "$guest_build/macos-arm64/libswihomo_core.a") -headers $(printf '%q' "$guest_build/headers")"
    guest_cmd+=" -output $(printf '%q' "$guest_output")"
    "$SWIHOMO_XCODEBUILD_RUNNER" \
        --root "$SWIHOMO_IDROID_ROOT" \
        --ikernel "$SWIHOMO_IDROID_IKERNEL" \
        -- /bin/bash -c "$guest_cmd"
else
    xcodebuild -create-xcframework \
        -library "$BUILD_ROOT/ios-arm64/libswihomo_core.a" -headers "$BUILD_ROOT/headers" \
        -library "$BUILD_ROOT/ios-simulator-arm64/libswihomo_core.a" -headers "$BUILD_ROOT/headers" \
        -library "$BUILD_ROOT/macos-arm64/libswihomo_core.a" -headers "$BUILD_ROOT/headers" \
        -output "$OUTPUT"
fi
