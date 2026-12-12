cmake_minimum_required(VERSION 3.16)
project(mf_mathematics CXX)

set(CMAKE_CXX_STANDARD 17)
set(CMAKE_CXX_STANDARD_REQUIRED ON)
set(CMAKE_CXX_EXTENSIONS OFF)

# DLL 与测试程序统一输出到 build/bin,保证运行时能找到 DLL。
set(CMAKE_RUNTIME_OUTPUT_DIRECTORY ${CMAKE_BINARY_DIR}/bin)
set(CMAKE_ARCHIVE_OUTPUT_DIRECTORY ${CMAKE_BINARY_DIR}/lib)

# 非 Windows 上 SHARED 库属于 LIBRARY 产物，不受 RUNTIME 目录管，默认会落在 build/ 根。
# 统一收到 build/lib，与 ARCHIVE 一致，便于消费方 -L build/lib。
if(NOT WIN32)
    set(CMAKE_LIBRARY_OUTPUT_DIRECTORY ${CMAKE_BINARY_DIR}/lib)
endif()

# Eigen 头文件路径(编译命令的 -I)。默认取 vcpkg 安装位置,可 -DMF_EIGEN_INCLUDE_DIR=... 覆盖。
set(MF_EIGEN_INCLUDE_DIR
    "C:/Users/fsafsafsa/vcpkg/installed/x64-windows/include/eigen3"
    CACHE PATH "Eigen 头文件目录")

# SymEngine(符号计算)。默认取 vcpkg 安装位置,可 -DMF_SYMENGINE_ROOT=... 覆盖。
set(MF_SYMENGINE_ROOT
    "C:/Users/fsafsafsa/vcpkg/installed/x64-windows"
    CACHE PATH "SymEngine 安装根目录")

# ── 引擎内核（静态库）───────────────────────────────────────────────────────
#
# 除 api.cpp 外的全部实现。**不定义 MF_BUILD_DLL**，且域内头文件已不再使用
# MF_API —— 导出面只剩 api.h 的两个 C ABI 函数（见 mf_export.h）。
# 这样 DLL 边界不再暴露 std::string / std::vector / SymEngine::RCP，
# 内部函数签名也能自由重构而不牵动 ABI。
add_library(mf_mathematics_core STATIC
    registry.cpp
    introspect_api.cpp
    expr_api.cpp
    fractal_api.cpp
    symbolic_api.cpp
    plot_api.cpp
    number_theory/arithmetic_functions.cpp
    number_theory/core_algorithms.cpp
    number_theory/modular_arithmetic.cpp
    number_theory/prime_sieves.cpp
    number_theory/continued_fractions.cpp
    number_theory/zeta_interface.cpp
    number_theory/number_theory_api.cpp
    algebraic_topology/homology.cpp
    algebraic_topology/cohomology.cpp
    algebraic_topology/homotopy.cpp
    algebraic_topology/degree_fixedpoint.cpp
    algebraic_topology/persistent_homology.cpp
    algebraic_topology/at_api.cpp
    algebra/combinatorics.cpp
    algebra/number_theory.cpp
    algebra/analytic_geometry.cpp
    algebra/equation.cpp
    algebra/function.cpp
    algebra/expression.cpp
    algebra/inequality.cpp
    algebra/sequences.cpp
    algebra/algebra_api.cpp
    extras/extras.cpp
    extras/extras_api.cpp
    extras/analysis.cpp
    numerical/numerical_integration.cpp
    numerical/ode_solver.cpp
    numerical/interpolation.cpp
    numerical/error_stability.cpp
    numerical/optimization.cpp
    numerical/matrix_numerical.cpp
    numerical/numerical_api.cpp
    functional_analysis/normed_spaces.cpp
    functional_analysis/dual_spaces.cpp
    functional_analysis/linear_operators.cpp
    functional_analysis/spectral_theory.cpp
    functional_analysis/core_theorems.cpp
    functional_analysis/inner_product_spaces.cpp
    functional_analysis/fa_api.cpp
    calculus/derivatives.cpp
    calculus/integrals.cpp
    calculus/derivatives_app.cpp
    calculus/integrals_app.cpp
    calculus/series.cpp
    calculus/limits.cpp
    calculus/calculus_api.cpp
    real_analysis/differentiability.cpp
    real_analysis/sequence_limit.cpp
    real_analysis/real_numbers.cpp
    real_analysis/riemann_integral.cpp
    real_analysis/function_limit.cpp
    real_analysis/function_series.cpp
    real_analysis/real_analysis_api.cpp
    linear_algebra/vector_spaces.cpp
    linear_algebra/linear_transforms.cpp
    linear_algebra/inner_product.cpp
    linear_algebra/quadratic_forms.cpp
    linear_algebra/linear_systems.cpp
    linear_algebra/eigen.cpp
    linear_algebra/linear_algebra_api.cpp
    harmonic_analysis/fourier_series.cpp
    harmonic_analysis/fourier_transform.cpp
    harmonic_analysis/convolution.cpp
    harmonic_analysis/distributions.cpp
    harmonic_analysis/time_frequency.cpp
    harmonic_analysis/zeta_harmonic.cpp
    harmonic_analysis/harmonic_analysis_api.cpp
    measure_theory/set_systems.cpp
    measure_theory/measurable_functions.cpp
    measure_theory/measure_construction.cpp
    measure_theory/lebesgue_integral.cpp
    measure_theory/convergence_theorems.cpp
    measure_theory/probability_measure.cpp
    measure_theory/product_measure.cpp
    measure_theory/measure_theory_api.cpp
    probability/probability_space.cpp
    probability/random_variable.cpp
    probability/expectations.cpp
    probability/distributions.cpp
    probability/statistics.cpp
    probability/limits_theorems.cpp
    probability/hypothesis_test.cpp
    probability/nonparametric.cpp
    probability/anova.cpp
    probability/regression.cpp
    probability/time_series.cpp
    probability/probability_api.cpp
    complex_analysis/complex_integral.cpp
    complex_analysis/complex_topology.cpp
    complex_analysis/conformal.cpp
    complex_analysis/holomorphic.cpp
    complex_analysis/series.cpp
    complex_analysis/elementary_funcs.cpp
    complex_analysis/zeta.cpp
    complex_analysis/residue.cpp
    complex_analysis/complex_analysis_api.cpp
)

# ⚠ 两件事只能在非 Windows 上表达，而且都只在 Linux 侧暴露：
#
# ① POSITION_INDEPENDENT_CODE：这个静态库会被整个链进共享库 mf_mathematics。
#    CMake 只对 SHARED 目标自动开 PIC，STATIC 默认 OFF；漏掉时链接期报
#      relocation R_X86_64_32S against `...' can not be used when making a shared object;
#      recompile with -fPIC
#    Windows 没有 PIC 概念，MSVC 侧永远发现不了。
#
# ② CXX_VISIBILITY_PRESET hidden：ELF 默认导出所有全局符号，所以**光给 .so 目标**
#    设 hidden 不够 —— 静态库里的 .o 是默认可见性，链进来后照样导出。实测
#    nm -D 会列出成百上千个 T 符号，违背「导出面恰好两个」的契约。
#    给 core 也设 hidden 后，只有 mf_export.h 里标了 visibility(default) 的两个
#    C ABI 函数可见；测试仍能静态链接并调用内部函数（可见性只影响动态导出）。
if(NOT WIN32)
    set_target_properties(mf_mathematics_core PROPERTIES
        POSITION_INDEPENDENT_CODE ON
        CXX_VISIBILITY_PRESET hidden
        VISIBILITY_INLINES_HIDDEN ON)
endif()

target_include_directories(mf_mathematics_core
    PUBLIC ${CMAKE_CURRENT_SOURCE_DIR}
    PUBLIC ${MF_EIGEN_INCLUDE_DIR}
    PRIVATE ${CMAKE_CURRENT_SOURCE_DIR}/number_theory
)
# ── 平台相关的库名与头目录 ──────────────────────────────────────────────────
#
# Windows（vcpkg）：依赖是 .lib 导入库，SymEngine 的头由下面 MSVC 的 /external:I 传入
#                  （顺带抑制第三方头里的警告）。
# 其它平台（Linux/macOS）：用系统库名。SymEngine 若带 pkg-config 元数据（symengine.pc），
#                  优先用它的导入 target —— 头目录与传递依赖都由它带出来；
#                  没有 .pc 时退回 -lsymengine + 手工 -I。
if(WIN32)
    set(MF_SE_LIB    "${MF_SYMENGINE_ROOT}/lib/symengine.lib")
    set(MF_FLINT_LIB "${MF_SYMENGINE_ROOT}/lib/flint.lib")
    set(MF_GMP_LIB   "${MF_SYMENGINE_ROOT}/lib/gmp.lib")
    set(MF_MPFR_LIB  "${MF_SYMENGINE_ROOT}/lib/mpfr.lib")
    set(MF_SE_INCLUDE "")
else()
    find_package(PkgConfig QUIET)
    if(PkgConfig_FOUND)
        pkg_check_modules(MF_SE QUIET IMPORTED_TARGET symengine)
    endif()
    if(MF_SE_FOUND)
        set(MF_SE_LIB PkgConfig::MF_SE)
        set(MF_SE_INCLUDE "")
    else()
        # 没有 pkg-config 元数据（例如源码编到自定义前缀）：
        # 先在 ${MF_SYMENGINE_ROOT}/lib 与常见系统目录里找 libsymengine.so，
        # 再退回裸库名 -lsymengine。flint/gmp/mpfr 也一并给 -L，否则同理找不到。
        find_library(MF_SE_LIB_FILE NAMES symengine
                     PATHS "${MF_SYMENGINE_ROOT}/lib"
                           /usr/lib /usr/local/lib /usr/lib/x86_64-linux-gnu)
        if(MF_SE_LIB_FILE)
            set(MF_SE_LIB "${MF_SE_LIB_FILE}")
        else()
            set(MF_SE_LIB symengine)
        endif()
        set(MF_SE_INCLUDE "${MF_SYMENGINE_ROOT}/include")
        link_directories("${MF_SYMENGINE_ROOT}/lib")
    endif()
    set(MF_FLINT_LIB flint)
    set(MF_GMP_LIB   gmp)
    set(MF_MPFR_LIB  mpfr)
endif()

# PUBLIC：DLL 与各测试都链 core，SymEngine/FLINT/GMP/MPFR 由这里统一传递，
# 调用方不必再各自重复列一遍。
target_link_libraries(mf_mathematics_core PUBLIC
    ${MF_SE_LIB}
    ${MF_FLINT_LIB}
    ${MF_GMP_LIB}
    ${MF_MPFR_LIB}
)

# SymEngine 的头目录。Windows 下走 /external:I（见下），这里留空；
# 其它平台若没有 pkg-config 导入 target，就必须显式挂进来，否则
# #include <symengine/...> 全部失败（原实现只有 /external:I 一条路，正是 Linux 上编不动的主因）。
if(MF_SE_INCLUDE)
    target_include_directories(mf_mathematics_core PUBLIC ${MF_SE_INCLUDE})
endif()

if(MSVC)
    # SymEngine/GMP/FLINT 头文件标记为外部,抑制其内部警告(/W4 之外)
    target_compile_options(mf_mathematics_core PRIVATE
        /utf-8 /W4 /external:W0 /external:I "${MF_SYMENGINE_ROOT}/include")
endif()

# 拷贝 SymEngine 运行时 DLL 到输出目录,保证测试运行时能找到。
# 挂在 core 上（而不是 DLL 上）：测试链的是 core，若挂在 DLL 上，
# 单独构建某个测试目标就不会触发拷贝，该测试会因缺运行时 DLL 起不来。
if(WIN32)
    foreach(_dll symengine-0.14.dll flint-24.dll gmp-10.dll mpfr-6.dll pthreadVC3.dll)
        add_custom_command(TARGET mf_mathematics_core POST_BUILD
            COMMAND ${CMAKE_COMMAND} -E copy_if_different
                "${MF_SYMENGINE_ROOT}/bin/${_dll}" $<TARGET_FILE_DIR:mf_mathematics_core>)
    endforeach()
endif()

# ── 对外 DLL：只含 C ABI 包装 ────────────────────────────────────────────────
#
# 这是**唯一**定义 MF_BUILD_DLL 的目标，也就是唯一会 dllexport 的目标；
# 域内头文件早已不用 MF_API，所以导出面恰好是 api.h 里那两个函数。
add_library(mf_mathematics SHARED api.cpp)
target_link_libraries(mf_mathematics PRIVATE mf_mathematics_core)
target_compile_definitions(mf_mathematics PRIVATE MF_BUILD_DLL)

if(MSVC)
    target_compile_options(mf_mathematics PRIVATE /utf-8 /W4)
    # ⚠ 必须强制全量纳入 core。
    # 每个 *_api.cpp 靠一个**没有外部引用的全局对象**注册：
    #     struct Registrar { Registrar() { register_all(); } };
    #     const Registrar g_xxx_registrar;
    # 链接静态库时，链接器只抽取"解决了未定义符号"的目标文件；这些注册器
    # 不被任何符号引用 → 整个 *_api.cpp 被丢弃 → 注册表为空 → 424 个 action
    # 集体消失。而这种失效是**静默的**：DLL 照常加载、function_exists 照常
    # 能调，只是每个 action 都返回"未找到函数: xxx"。
    # 守住它的是对 list_functions 的 count == 424 断言（见 tests/）。
    target_link_options(mf_mathematics PRIVATE
        "/WHOLEARCHIVE:$<TARGET_FILE:mf_mathematics_core>")
else()
    # GNU ld / lld 的等价写法。漏掉的症状与 Windows 完全相同、且同样静默：
    # *.so 编得出来、也能 dlopen，但注册表为空，每个 action 都返回"未找到函数"。
    # 守门断言还是 probe_call list_functions 的 count == 424。
    target_link_options(mf_mathematics PRIVATE
        "-Wl,--whole-archive" "$<TARGET_FILE:mf_mathematics_core>" "-Wl,--no-whole-archive"
        # ⚠ 必须：SymEngine 源码默认编成**静态库**（BUILD_SHARED_LIBS 默认 OFF），
        # 它自己的符号是别人编好的 .o，CXX_VISIBILITY_PRESET 管不到。
        # 不排除时 nm -D 会列出 1800+ 个 T 符号（实测 1820，例如
        # yy::yylex(SymEngine::Parser...)），违背「导出面恰好两个」的契约。
        # --exclude-libs,ALL 把所有静态库来源的符号一并置为 local。
        "-Wl,--exclude-libs,ALL")

    # GCC 默认导出所有符号；本项目契约是"导出面恰好两个"。
    # 配合 mf_export.h 的 __attribute__((visibility("default")))，才能做到。
    set_target_properties(mf_mathematics PROPERTIES
        CXX_VISIBILITY_PRESET hidden
        VISIBILITY_INLINES_HIDDEN ON)
endif()

# ── 对外链接入口 ────────────────────────────────────────────────────────────
#
# 命名空间化别名，消费方（CI 上的准确性套件、其它工具）据此链接，
# 不必依赖本工程内部的目标名：
#
#   MFMath::engine —— 全部数学实现（静态库）。要直接调 C++ 函数链它，
#                     例如把 v1 的 2180 条准确性用例改写成 C++ runner。
#   MFMath::cabi   —— 只有两个导出函数的薄 DLL。宿主 / JS 桥这类
#                     跨语言消费者链它。
#
# ⚠ 自己另建导出 DLL 并链 MFMath::engine 时，**必须**加 /WHOLEARCHIVE：
#   每个 *_api.cpp 靠"没有外部引用的全局注册器"注册，不加就会被链接器
#   整个丢弃，注册表变空，而失效是静默的。
add_library(MFMath::engine ALIAS mf_mathematics_core)
add_library(MFMath::cabi   ALIAS mf_mathematics)

# ── 测试 ────────────────────────────────────────────────────────────────────
enable_testing()

# 极限契约：确定形式必须给对；不定式要么给对、要么如实拒绝（不给假值）
add_executable(test_limits tests/test_limits.cpp)
target_link_libraries(test_limits PRIVATE mf_mathematics mf_mathematics_core
    ${MF_SE_LIB}
    ${MF_FLINT_LIB}
    ${MF_GMP_LIB}
    ${MF_MPFR_LIB})
target_include_directories(test_limits PRIVATE ${CMAKE_CURRENT_SOURCE_DIR} ${MF_SYMENGINE_ROOT}/include)
if(MSVC)
    target_compile_options(test_limits PRIVATE /utf-8 /W4)
endif()
add_test(NAME limits COMMAND test_limits)

# 复网格契约：complex_grid 是复变函数可视化唯一的数据来源，钉住它的返回结构、
# 索引布局、null/nan 语义、unsupported 与点数上限（写法与 test_limits 一致：
# 库的链接是 PRIVATE，所以这里必须显式再链一次 symengine/flint/gmp/mpfr）
add_executable(test_complex_grid tests/test_complex_grid.cpp)
target_link_libraries(test_complex_grid PRIVATE mf_mathematics mf_mathematics_core
    ${MF_SE_LIB}
    ${MF_FLINT_LIB}
    ${MF_GMP_LIB}
    ${MF_MPFR_LIB})
target_include_directories(test_complex_grid PRIVATE ${CMAKE_CURRENT_SOURCE_DIR} ${MF_SYMENGINE_ROOT}/include)
if(MSVC)
    target_compile_options(test_complex_grid PRIVATE /utf-8 /W4)
endif()
add_test(NAME complex_grid COMMAND test_complex_grid)

add_executable(test_number_theory tests/test_number_theory.cpp)
target_link_libraries(test_number_theory PRIVATE mf_mathematics mf_mathematics_core)
target_include_directories(test_number_theory PRIVATE ${CMAKE_CURRENT_SOURCE_DIR})
if(MSVC)
    target_compile_options(test_number_theory PRIVATE /utf-8 /W4)
endif()
add_test(NAME number_theory COMMAND test_number_theory)

add_executable(test_algebraic_topology tests/test_algebraic_topology.cpp)
target_link_libraries(test_algebraic_topology PRIVATE mf_mathematics mf_mathematics_core)
target_include_directories(test_algebraic_topology PRIVATE ${CMAKE_CURRENT_SOURCE_DIR})
if(MSVC)
    target_compile_options(test_algebraic_topology PRIVATE /utf-8 /W4)
endif()
add_test(NAME algebraic_topology COMMAND test_algebraic_topology)

add_executable(test_algebra tests/test_algebra.cpp)
target_link_libraries(test_algebra PRIVATE mf_mathematics mf_mathematics_core)
target_include_directories(test_algebra PRIVATE ${CMAKE_CURRENT_SOURCE_DIR})
if(MSVC)
    target_compile_options(test_algebra PRIVATE /utf-8 /W4)
endif()
add_test(NAME algebra COMMAND test_algebra)

add_executable(test_numerical tests/test_numerical.cpp)
target_link_libraries(test_numerical PRIVATE mf_mathematics mf_mathematics_core)
target_include_directories(test_numerical PRIVATE ${CMAKE_CURRENT_SOURCE_DIR} ${MF_EIGEN_INCLUDE_DIR})
if(MSVC)
    target_compile_options(test_numerical PRIVATE /utf-8 /W4)
endif()
add_test(NAME numerical COMMAND test_numerical)

add_executable(test_functional_analysis tests/test_functional_analysis.cpp)
target_link_libraries(test_functional_analysis PRIVATE mf_mathematics mf_mathematics_core)
target_include_directories(test_functional_analysis PRIVATE ${CMAKE_CURRENT_SOURCE_DIR} ${MF_EIGEN_INCLUDE_DIR})
if(MSVC)
    target_compile_options(test_functional_analysis PRIVATE /utf-8 /W4)
endif()
add_test(NAME functional_analysis COMMAND test_functional_analysis)

add_executable(test_calculus tests/test_calculus.cpp)
# 需要 SymEngine 头/库：本测试里有一条"求导自证" —— 对积分结果求导再与原式数值比对
# （原函数形式不唯一，比字符串会误判；求导才是"这条积分规则对不对"的直接判据）。
# 库的链接是 PRIVATE，所以这里必须显式再链一次 symengine/flint/gmp/mpfr。
target_link_libraries(test_calculus PRIVATE mf_mathematics mf_mathematics_core
    ${MF_SE_LIB}
    ${MF_FLINT_LIB}
    ${MF_GMP_LIB}
    ${MF_MPFR_LIB})
target_include_directories(test_calculus PRIVATE ${CMAKE_CURRENT_SOURCE_DIR}
    ${MF_SYMENGINE_ROOT}/include)
if(MSVC)
    target_compile_options(test_calculus PRIVATE /utf-8 /W4
        /external:W0 /external:I "${MF_SYMENGINE_ROOT}/include")
endif()
add_test(NAME calculus COMMAND test_calculus)

add_executable(test_real_analysis tests/test_real_analysis.cpp)
target_link_libraries(test_real_analysis PRIVATE mf_mathematics mf_mathematics_core)
target_include_directories(test_real_analysis PRIVATE ${CMAKE_CURRENT_SOURCE_DIR})
if(MSVC)
    target_compile_options(test_real_analysis PRIVATE /utf-8 /W4)
endif()
add_test(NAME real_analysis COMMAND test_real_analysis)

add_executable(test_linear_algebra tests/test_linear_algebra.cpp)
target_link_libraries(test_linear_algebra PRIVATE mf_mathematics mf_mathematics_core)
target_include_directories(test_linear_algebra PRIVATE ${CMAKE_CURRENT_SOURCE_DIR} ${MF_EIGEN_INCLUDE_DIR})
if(MSVC)
    target_compile_options(test_linear_algebra PRIVATE /utf-8 /W4 /external:W0 /external:I "${MF_EIGEN_INCLUDE_DIR}")
endif()
add_test(NAME linear_algebra COMMAND test_linear_algebra)

add_executable(test_harmonic_analysis tests/test_harmonic_analysis.cpp)
target_link_libraries(test_harmonic_analysis PRIVATE mf_mathematics mf_mathematics_core)
target_include_directories(test_harmonic_analysis PRIVATE ${CMAKE_CURRENT_SOURCE_DIR})
if(MSVC)
    target_compile_options(test_harmonic_analysis PRIVATE /utf-8 /W4)
endif()
add_test(NAME harmonic_analysis COMMAND test_harmonic_analysis)

add_executable(test_measure_theory tests/test_measure_theory.cpp)
target_link_libraries(test_measure_theory PRIVATE mf_mathematics mf_mathematics_core)
target_include_directories(test_measure_theory PRIVATE ${CMAKE_CURRENT_SOURCE_DIR})
if(MSVC)
    target_compile_options(test_measure_theory PRIVATE /utf-8 /W4)
endif()
add_test(NAME measure_theory COMMAND test_measure_theory)

add_executable(test_probability tests/test_probability.cpp)
target_link_libraries(test_probability PRIVATE mf_mathematics mf_mathematics_core)
target_include_directories(test_probability PRIVATE ${CMAKE_CURRENT_SOURCE_DIR})
if(MSVC)
    target_compile_options(test_probability PRIVATE /utf-8 /W4)
endif()
add_test(NAME probability COMMAND test_probability)

add_executable(test_complex_analysis tests/test_complex_analysis.cpp)
target_link_libraries(test_complex_analysis PRIVATE mf_mathematics mf_mathematics_core)
target_include_directories(test_complex_analysis PRIVATE ${CMAKE_CURRENT_SOURCE_DIR})
if(MSVC)
    target_compile_options(test_complex_analysis PRIVATE /utf-8 /W4)
endif()
add_test(NAME complex_analysis COMMAND test_complex_analysis)

# 符号 API 契约测试：钉住实际反馈过的缺陷（含参实根性、极值字段语义、
# 化简择优、因式分解根式归约、机器记号外泄、参数错误信息）
add_executable(test_symbolic_contract tests/test_symbolic_contract.cpp)
target_link_libraries(test_symbolic_contract PRIVATE mf_mathematics mf_mathematics_core
    ${MF_SE_LIB}
    ${MF_FLINT_LIB}
    ${MF_GMP_LIB}
    ${MF_MPFR_LIB})
# 该套件直接包含 special_numeric.h 做数值实现自检，故需要 SymEngine 头文件
target_include_directories(test_symbolic_contract PRIVATE ${CMAKE_CURRENT_SOURCE_DIR}
    ${MF_SYMENGINE_ROOT}/include)
if(MSVC)
    target_compile_options(test_symbolic_contract PRIVATE /utf-8 /W4
        /external:W0 /external:I "${MF_SYMENGINE_ROOT}/include")
endif()
add_test(NAME symbolic_contract COMMAND test_symbolic_contract)

add_executable(probe_bugs tests/probe_bugs.cpp)
target_link_libraries(probe_bugs PRIVATE mf_mathematics_core
    ${MF_SE_LIB}
    ${MF_FLINT_LIB}
    ${MF_GMP_LIB}
    ${MF_MPFR_LIB})
target_include_directories(probe_bugs PRIVATE ${CMAKE_CURRENT_SOURCE_DIR}
    ${MF_SYMENGINE_ROOT}/include)
if(MSVC)
    target_compile_options(probe_bugs PRIVATE /utf-8 /W4
        /external:W0 /external:I "${MF_SYMENGINE_ROOT}/include")
endif()
add_test(NAME probe_bugs COMMAND probe_bugs)

# SymEngine::solve 安全性实测探针：在独立进程里试探各类方程，
# 用于确定 safe_solve 的超越函数黑名单能放宽到哪一步（崩溃点即证据）。
add_executable(probe_solve_safety tests/probe_solve_safety.cpp)
target_link_libraries(probe_solve_safety PRIVATE mf_mathematics_core
    ${MF_SE_LIB}
    ${MF_FLINT_LIB}
    ${MF_GMP_LIB}
    ${MF_MPFR_LIB})
target_include_directories(probe_solve_safety PRIVATE ${CMAKE_CURRENT_SOURCE_DIR}
    ${MF_SYMENGINE_ROOT}/include)
if(MSVC)
    target_compile_options(probe_solve_safety PRIVATE /utf-8 /W4
        /external:W0 /external:I "${MF_SYMENGINE_ROOT}/include")
endif()

# 通用调用探针：不必启动宿主就能直接观察引擎对某组输入的真实返回，
# 用于核对字段语义、错误信息、记号外泄等「契约」层面的问题。
add_executable(probe_call tests/probe_call.cpp)
target_link_libraries(probe_call PRIVATE mf_mathematics mf_mathematics_core)
target_include_directories(probe_call PRIVATE ${CMAKE_CURRENT_SOURCE_DIR})
if(MSVC)
    target_compile_options(probe_call PRIVATE /utf-8 /W4)
endif()

# 数值扫描内部行为诊断探针（非回归）
add_executable(probe_scan tests/probe_scan.cpp)
target_link_libraries(probe_scan PRIVATE mf_mathematics_core
    ${MF_SE_LIB}
    ${MF_FLINT_LIB}
    ${MF_GMP_LIB}
    ${MF_MPFR_LIB})
target_include_directories(probe_scan PRIVATE ${CMAKE_CURRENT_SOURCE_DIR}
    ${MF_SYMENGINE_ROOT}/include)
if(MSVC)
    target_compile_options(probe_scan PRIVATE /utf-8 /W4
        /external:W0 /external:I "${MF_SYMENGINE_ROOT}/include")
endif()