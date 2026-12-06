#!/usr/bin/env bash
# build-linux.sh — 在 Linux 上产出 libmf_mathematics.so（CI / WSL / 真机通用）
#
# 用法：
#   bash MF_Mathematics/scripts/build-linux.sh              # 编库 + 全部测试 + 守门 + 打包
#   SKIP_TESTS=1 bash MF_Mathematics/scripts/build-linux.sh # 只编库与探针（2 GB 机器用）
#   JOBS=2 bash MF_Mathematics/scripts/build-linux.sh       # 限制并发（2 核服务器）
#
# 环境变量：
#   SYMENGINE_VERSION  默认 v0.14.0（与 Windows/vcpkg 侧一致，代码用到 solve_trig / solve_rational）
#   SYMENGINE_PREFIX   默认 $HOME/.local/symengine
#   JOBS               默认 nproc
#   SKIP_TESTS         非空则跳过 16 个测试目标（ctest 也随之跳过）
#
# 为什么固定自编 SymEngine 0.14：
#   发行版自带版本通常 < 0.14，装上后 pkg-config 会挑到旧版，而本工程用了
#   SymEngine::solve_trig / solve_rational（symbolic_util.h）。所以**故意不装**
#   libsymengine-dev，统一从源码编到独立前缀，版本可复现。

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

# ── 1. 依赖 ────────────────────────────────────────────────────────────────
log "1/6 安装依赖"
if command -v apt-get >/dev/null 2>&1; then
    $SUDO apt-get update -qq
    $SUDO apt-get install -y -qq \
        build-essential cmake pkg-config git patchelf \
        libeigen3-dev libgmp-dev libmpfr-dev libflint-dev
else
    echo "非 apt 系统：请自行确保 cmake / g++ / eigen3 / gmp / mpfr / flint 的开发包已安装"
fi

# ── 2. SymEngine 0.14（固定版本，独立前缀）───────────────────────────────
log "2/6 SymEngine $SYMENGINE_VERSION → $SYMENGINE_PREFIX"
if [ -f "$SYMENGINE_PREFIX/lib/libsymengine.so" ]; then
    echo "已存在，跳过编译：$SYMENGINE_PREFIX"
else
    TMP="$(mktemp -d)"
    trap 'rm -rf "$TMP"' EXIT
    git clone --depth 1 --branch "$SYMENGINE_VERSION" \
        https://github.com/symengine/symengine "$TMP/se"
    cmake -S "$TMP/se" -B "$TMP/se/build" \
        -DCMAKE_BUILD_TYPE=Release \
        -DCMAKE_INSTALL_PREFIX="$SYMENGINE_PREFIX" \
        -DBUILD_TESTS=OFF -DBUILD_BENCHMARKS=OFF
    cmake --build "$TMP/se/build" -j"$JOBS"
    cmake --install "$TMP/se/build"
    rm -rf "$TMP"
    trap - EXIT
fi

# 让 pkg-config 优先命中我们编的 0.14（而不是系统里的旧版）
export PKG_CONFIG_PATH="$SYMENGINE_PREFIX/lib/pkgconfig:${PKG_CONFIG_PATH:-}"

# ── 3. 编译引擎 ────────────────────────────────────────────────────────────
log "3/6 编译引擎（-j$JOBS）"
cmake -S "$ROOT" -B "$BUILD" \
    -DCMAKE_BUILD_TYPE=Release \
    -DMF_SYMENGINE_ROOT="$SYMENGINE_PREFIX" \
    -DMF_EIGEN_INCLUDE_DIR=/usr/include/eigen3

if [ -n "$SKIP_TESTS" ]; then
    echo "SKIP_TESTS=1 → 只编库与探针"
    cmake --build "$BUILD" -j"$JOBS" --target mf_mathematics probe_call
else
    cmake --build "$BUILD" -j"$JOBS"
fi

SO="$BUILD/lib/libmf_mathematics.so"
[ -f "$SO" ] || die "没有产出 $SO"

# ── 4. 三条守门（与 Windows 侧同一套契约）─────────────────────────────────
log "4/6 守门"
if [ -z "$SKIP_TESTS" ]; then
    ctest --test-dir "$BUILD" --output-on-failure || die "ctest 未全绿"
else
    echo "（已跳过 ctest：SKIP_TESTS=1）"
fi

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
echo "导出面 = $syms✓"

# ── 5. 打包 ────────────────────────────────────────────────────────────────
log "5/6 打包到 dist/"
rm -rf "$DIST"
mkdir -p "$DIST"
cp "$SO" "$DIST/"
# 一起带上 SymEngine 运行时（服务器上不需要编译器，只要有这几个 .so）
cp -a "$SYMENGINE_PREFIX"/lib/libsymengine.so* "$DIST/" 2>/dev/null || true
# 让 .so 优先从自己所在目录找依赖 → 部署就是"拷一个目录"
patchelf --set-rpath '$ORIGIN' "$DIST/libmf_mathematics.so" 2>/dev/null \
    || echo "（patchelf 不可用，运行时请设 LD_LIBRARY_PATH）"

# 依赖清单，便于在服务器上核对缺什么
ldd "$DIST/libmf_mathematics.so" > "$DIST/ldd.txt" 2>&1 || true

# 记录 glibc 要求（与服务器对齐时看这一行）
glibc_min="$( (objdump -T "$DIST/libmf_mathematics.so" 2>/dev/null || true) \
    | grep -o 'GLIBC_[0-9.]*' | sort -V -u | tail -1 || true)"
echo "glibc 要求: ${glibc_min:-未知}   （Ubuntu 22.04 = GLIBC_2.35）"

# 服务器端安装说明
cat > "$DIST/INSTALL-server.sh" <<'EOS'
#!/usr/bin/env bash
# 在目标服务器上执行（不需要编译器）。把本目录整体拷过来后运行。
set -euo pipefail
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
sudo apt-get update -qq
# SymEngine 的运行时依赖（Ubuntu 22.04 的包名）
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
  libsymengine.so.14*      SymEngine 0.14.0 运行时（已设 rpath=$ORIGIN）
  ldd.txt                  依赖清单
  INSTALL-server.sh        服务器端一键安装 + 自检（不需要编译器）

用法（C++）：
  g++ -std=c++17 main.cpp -I <repo>/MF_Mathematics -L . -lmf_mathematics
用法（Python）：
  import ctypes; L = ctypes.CDLL("./libmf_mathematics.so")
  L.function_exists.restype = ctypes.c_bool        # ← 必须写 c_bool（C++ bool 是 1 字节）

注意：本产物在构建机上链接的 glibc 版本 = 见上方构建日志的 "glibc 要求"。
      目标机的 glibc 必须 ≥ 该版本（Ubuntu 22.04 = 2.35）。
EOT

log "6/6 完成"
echo "产物：$DIST"
ls -la "$DIST"
