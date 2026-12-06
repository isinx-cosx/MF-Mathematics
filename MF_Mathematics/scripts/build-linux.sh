#!/usr/bin/env bash
# build-linux.sh — 在 Linux 上产出 libmf_mathematics.so（CI / WSL / 真机通用）
#
# 用法：
#   bash build-linux.sh                # 全流程（= deps symengine engine guards package）
#   bash build-linux.sh deps          # 只装依赖
#   bash build-linux.sh symengine     # 只编 SymEngine 0.14 到独立前缀
#   bash build-linux.sh engine        # 只编引擎
#   bash build-linux.sh guards        # 只跑三条守门
#   bash build-linux.sh package       # 只打包 dist/
#
# 分步是为了 CI：失败的那一步在 Actions 里直接就是步骤名，不必翻日志定位阶段。
#
# 环境变量：
#   SYMENGINE_VERSION  默认 v0.14.0（与 Windows/vcpkg 侧一致；代码用到 solve_trig / solve_rational）
#   SYMENGINE_PREFIX   默认 $HOME/.local/symengine
#   JOBS               默认 nproc
#   SKIP_TESTS         非空则跳过 16 个测试目标与 ctest（2 GB 机器用）
#
# 为什么固定自编 SymEngine 0.14：发行版自带版本通常 < 0.14，装上后 pkg-config 会挑到
# 旧版，而本工程用了 SymEngine::solve_trig / solve_rational。所以**故意不装**
# libsymengine-dev，统一从源码编到独立前缀，版本可复现。

set -euo pipefail

SYMENGINE_VERSION="${SYMENGINE_VERSION:-v0.14.0}"
SYMENGINE_PREFIX="${SYMENGINE_PREFIX:-$HOME/.local/symengine}"
JOBS="${JOBS:-$(nproc)}"
SKIP_TESTS="${SKIP_TESTS:-}"

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"   # → MF_Mathematics/
BUILD="$ROOT/build-linux"
DIST="$ROOT/dist"

log() { printf '\n\033[1m==== %s ====\033[0m\n' "$*"; }
die() { printf '\n\033[31m[FAIL] %s\033[0m\n' "$*" >&2; exit 1; }

SUDO=""
if [ "$(id -u)" -ne 0 ] && command -v sudo >/dev/null 2>&1; then SUDO="sudo"; fi

# 每个需要 SymEngine 的子命令都自己导出，避免依赖"上一条命令的 export 还在"
setup_env() {
    export PKG_CONFIG_PATH="$SYMENGINE_PREFIX/lib/pkgconfig:${PKG_CONFIG_PATH:-}"
}

# ── deps ───────────────────────────────────────────────────────────────────
do_deps() {
    log "依赖"
    if command -v apt-get >/dev/null 2>&1; then
        $SUDO apt-get update -qq
        $SUDO apt-get install -y -qq \
            build-essential cmake pkg-config git patchelf \
            libeigen3-dev libgmp-dev libmpfr-dev libflint-dev
    else
        echo "非 apt 系统：请自行确保 cmake / g++ / eigen3 / gmp / mpfr / flint 的开发包已安装"
    fi
    # 打一份版本信息，排查时最有用
    cmake --version | head -1
    g++ --version | head -1
}

# ── symengine ──────────────────────────────────────────────────────────────
do_symengine() {
    log "SymEngine $SYMENGINE_VERSION → $SYMENGINE_PREFIX"
    if [ -f "$SYMENGINE_PREFIX/lib/libsymengine.so" ]; then
        echo "已存在，跳过编译：$SYMENGINE_PREFIX"
        return 0
    fi
    TMP="$(mktemp -d)"
    trap 'rm -rf "$TMP"' EXIT
    git clone --depth 1 --branch "$SYMENGINE_VERSION" \
        https://github.com/symengine/symengine "$TMP/se"
    echo "--- SymEngine 的 CMake 版本要求 ---"
    grep -m1 -i 'cmake_minimum_required' "$TMP/se/CMakeLists.txt" || true
    cmake -S "$TMP/se" -B "$TMP/se/build" \
        -DCMAKE_BUILD_TYPE=Release \
        -DCMAKE_INSTALL_PREFIX="$SYMENGINE_PREFIX" \
        -DBUILD_TESTS=OFF -DBUILD_BENCHMARKS=OFF
    cmake --build "$TMP/se/build" -j"$JOBS"
    cmake --install "$TMP/se/build"
    rm -rf "$TMP"
    trap - EXIT
}

# ── engine ─────────────────────────────────────────────────────────────────
do_engine() {
    setup_env
    log "编译引擎（-j$JOBS）"
    cmake -S "$ROOT" -B "$BUILD" \
        -DCMAKE_BUILD_TYPE=Release \
        -DMF_SYMENGINE_ROOT="$SYMENGINE_PREFIX" \
        -DMF_EIGEN_INCLUDE_DIR=/usr/include/eigen3
    echo "--- 依赖解析结果 ---"
    grep -E 'MF_SE_LIB|MF_SE_INCLUDE|MF_FLINT_LIB' "$BUILD/CMakeCache.txt" 2>/dev/null || true
    if [ -n "$SKIP_TESTS" ]; then
        echo "SKIP_TESTS=1 → 只编库与探针"
        cmake --build "$BUILD" -j"$JOBS" --target mf_mathematics probe_call
    else
        cmake --build "$BUILD" -j"$JOBS"
    fi
    [ -f "$BUILD/lib/libmf_mathematics.so" ] || die "没有产出 $BUILD/lib/libmf_mathematics.so"
}

# ── ctest ──────────────────────────────────────────────────────────────────
# 与 guards 分开：契约测试（16 个套件的数学断言）与「构建契约」（count/导出面）
# 失败的含义完全不同，CI 里要能分辨，也要能"测试红了但仍产出产物"。
do_ctest() {
    log "契约测试 ctest"
    if [ -n "$SKIP_TESTS" ]; then
        echo "（SKIP_TESTS=1，跳过）"
        return 0
    fi
    ctest --test-dir "$BUILD" --output-on-failure
}

# ── guards ─────────────────────────────────────────────────────────────────
do_guards() {
    setup_env
    log "构建守门（count / 导出面）"
    SO="$BUILD/lib/libmf_mathematics.so"
    [ -f "$SO" ] || die "先跑 engine：$SO 不存在"

    if ! out="$("$BUILD/bin/probe_call" list_functions '{}' 2>/dev/null)"; then
        die "probe_call 运行失败：多半是运行时找不到 libsymengine.so。
  试试：LD_LIBRARY_PATH=$SYMENGINE_PREFIX/lib $BUILD/bin/probe_call list_functions '{}'"
    fi
    count="$(printf '%s' "$out" | sed -n 's/.*"count":\([0-9]\+\).*/\1/p')"
    [ "$count" = "424" ] || die "注册表守门失败：count=$count（应为 424）。
  若为 0 → --whole-archive 没生效（CMakeLists.txt 的 else() 分支）；
  若为空 → probe_call 起不来，多半是找不到 libsymengine.so"
    echo "count = $count ✓"

    syms="$(nm -D --defined-only "$SO" | awk '$2=="T"{print $3}' | sort | tr '\n' ' ')"
    [ "$syms" = "function_exists math_call " ] || die "导出面守门失败：得到 [$syms]（应恰好 function_exists / math_call）。
  检查 CXX_VISIBILITY_PRESET hidden 与 mf_export.h 的 visibility(default)"
    echo "导出面 = ${syms}✓"
}

# ── package ────────────────────────────────────────────────────────────────
do_package() {
    log "打包到 dist/"
    SO="$BUILD/lib/libmf_mathematics.so"
    [ -f "$SO" ] || die "先跑 engine：$SO 不存在"
    rm -rf "$DIST"
    mkdir -p "$DIST"
    cp "$SO" "$DIST/"
    cp -a "$SYMENGINE_PREFIX"/lib/libsymengine.so* "$DIST/" 2>/dev/null || true
    patchelf --set-rpath '$ORIGIN' "$DIST/libmf_mathematics.so" 2>/dev/null \
        || echo "（patchelf 不可用，运行时请设 LD_LIBRARY_PATH）"

    ldd "$DIST/libmf_mathematics.so" > "$DIST/ldd.txt" 2>&1 || true

    glibc_min="$( (objdump -T "$DIST/libmf_mathematics.so" 2>/dev/null || true) \
        | grep -o 'GLIBC_[0-9.]*' | sort -V -u | tail -1 || true)"
    echo "glibc 要求: ${glibc_min:-未知}   （Ubuntu 22.04 = GLIBC_2.35）"

    cat > "$DIST/INSTALL-server.sh" <<'EOS'
#!/usr/bin/env bash
# 在目标服务器上执行（不需要编译器）。把本目录整体拷过来后运行。
set -euo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
sudo apt-get update -qq
sudo apt-get install -y -qq libflint17 libgmp10 libmpfr6 || true
echo
echo "自检："
python3 - "$DIR" <<'PY'
import ctypes, os, sys
d = sys.argv[1]
os.environ["LD_LIBRARY_PATH"] = d + ":" + os.environ.get("LD_LIBRARY_PATH", "")
L = ctypes.CDLL(os.path.join(d, "libmf_mathematics.so"))
L.function_exists.restype = ctypes.c_bool
L.function_exists.argtypes = [ctypes.c_char_p]
L.math_call.restype = ctypes.c_int
L.math_call.argtypes = [ctypes.c_char_p, ctypes.c_char_p, ctypes.c_char_p, ctypes.c_int]
print("function_exists('integrate') =", L.function_exists(b"integrate"))
buf = ctypes.create_string_buffer(1 << 16)
n = L.math_call(b"expr_eval", b'{"expr":"x^2+1","x":3}', buf, len(buf))
print("expr_eval =", buf.raw[:n].decode())
PY
EOS
    chmod +x "$DIST/INSTALL-server.sh"

    cat > "$DIST/README.txt" <<'EOT'
libmf_mathematics.so —— Linux x86_64 构建产物
================================================
内容：
  libmf_mathematics.so     引擎本体（导出恰好两个符号：function_exists / math_call）
  libsymengine.so.14*      SymEngine 运行时（已设 rpath=$ORIGIN）
  ldd.txt                  依赖清单
  INSTALL-server.sh        服务器端一键安装 + 自检（不需要编译器）

用法（C++）：
  g++ -std=c++17 main.cpp -I <repo>/MF_Mathematics -L . -lmf_mathematics
用法（Python）：
  import ctypes; L = ctypes.CDLL("./libmf_mathematics.so")
  L.function_exists.restype = ctypes.c_bool        # ← 必须写 c_bool（C++ bool 是 1 字节）

注意：目标机的 glibc 必须 ≥ 本产物要求的版本（见构建日志 “glibc 要求”）。
      在 Ubuntu 22.04 上构建 → 要求 GLIBC_2.35。
EOT

    log "完成"
    ls -la "$DIST"
}

case "${1:-all}" in
    deps)      do_deps ;;
    symengine) do_symengine ;;
    engine)    do_engine ;;
    ctest)     do_ctest ;;
    guards)    do_guards ;;
    package)   do_package ;;
    all)
        do_deps
        do_symengine
        do_engine
        do_ctest
        do_guards
        do_package
        ;;
    *) die "未知子命令：$1（可用：deps symengine engine ctest guards package all）" ;;
esac
