// mf_export.h — 共享库导出/导入宏。
//
// 构建 DLL/.so 时(mf_mathematics 目标定义 MF_BUILD_DLL)符号导出;
// 调用方链接导入库/共享库时符号按 dllimport 声明（Windows）。
//
// 平台差异：
//   · Windows：__declspec(dllexport / dllimport)，导入库是 .lib；
//   · Linux/macOS：ELF/Mach-O 默认导出全部符号，导出面靠**可见性**收窄——
//     mf_mathematics 目标设了 CXX_VISIBILITY_PRESET hidden（见 CMakeLists.txt），
//     所以这里必须显式标 default；否则两个 C ABI 函数会被一起藏起来，
//     表现为"库加载成功，但 dlsym 全都找不到"。
//   · 消费方在非 Windows 上不需要任何标注（这里是空宏）。

#pragma once

#if defined(_WIN32)
#ifdef MF_BUILD_DLL
#define MF_API __declspec(dllexport)
#else
#define MF_API __declspec(dllimport)
#endif
#else
#ifdef MF_BUILD_DLL
#define MF_API __attribute__((visibility("default")))
#else
#define MF_API
#endif
#endif
