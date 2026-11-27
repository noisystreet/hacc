// `-arch` 的取值解析与设备架构探测。
//
// B1 的「三级优先」在这里落地：
//   ① 显式 `-arch=sm_XY` → 原样使用
//   ② `-arch=native`     → **探测本机**设备（见 detect_device_arch）
//   ③ 未指定             → 回退 sm_80 **并在 stderr 提示**
//
// 为什么第 ② 级要显式写 `native`、而不是「未指定就自动探测」：B7 要求
// 「同一源码 → 同一产物，保证 golden 回归可复现」。若默认就探测，同一份源码在
// 不同机器上会产出不同 PTX，而 coblas 会把 PTX 内嵌进库分发 —— 构建机环境会
// 悄悄混进产物里。写成 `native` 就把这个选择变成**显式**的。
#ifndef HACC_SUPPORT_CUDA_ARCH_HPP
#define HACC_SUPPORT_CUDA_ARCH_HPP

#include <string>

namespace hacc::support {

// 探测本机第 0 号 CUDA 设备的 compute capability，返回 NVPTX 形式（如 "sm_89"）。
//
// **不引入构建期 CUDA 依赖**：用 dlopen("libcuda.so.1") 取 Driver API 入口，
// 所以没装 CUDA Toolkit / 没有驱动的机器照样能构建、能跑（这里返回空串）。
// 失败时返回空串并写 *error（不抛），由调用方决定当警告还是当错误。
std::string detect_device_arch(std::string* error);

// 把 `-arch` 的取值解析成具体的 sm_XX（就地改写 *arch）。
//   空        → "sm_80"，并在 stderr 打一行提示（第 ③ 级）
//   "native"  → 探测；探测失败返回 false 并写 *error（第 ② 级，显式请求就该报错而不是静默降级）
//   其它      → 原样透传（第 ① 级；不校验格式，与改动前一致）
bool resolve_arch(std::string* arch, std::string* error);

}  // namespace hacc::support

#endif  // HACC_SUPPORT_CUDA_ARCH_HPP
