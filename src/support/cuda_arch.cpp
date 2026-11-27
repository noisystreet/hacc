#include "support/cuda_arch.hpp"

#include <dlfcn.h>

#include <cstdio>

namespace hacc::support {
namespace {

// CUDA Driver API 的最小声明集 —— **刻意不 include <cuda.h>**：
// 那会让 hacc 的构建依赖本机装没装 CUDA Toolkit。这里只用 4 个符号，
// 而且 cuInit / cuDeviceGet / cuDeviceGetAttribute 十多年没变过签名。
// 属性编号取自 CUDA 的 cuda.h（已在本机核对：MAJOR = 75、MINOR = 76）。
using CuResult = int;
using CuDevice = int;

constexpr CuResult kCuSuccess = 0;
constexpr int kAttrComputeCapMajor = 75;  // CU_DEVICE_ATTRIBUTE_COMPUTE_CAPABILITY_MAJOR
constexpr int kAttrComputeCapMinor = 76;  // CU_DEVICE_ATTRIBUTE_COMPUTE_CAPABILITY_MINOR

using CuInitFn = CuResult (*)(unsigned int);
using CuDeviceGetFn = CuResult (*)(CuDevice*, int);
using CuDeviceGetAttributeFn = CuResult (*)(int*, int, CuDevice);

void set_error(std::string* error, const char* msg) {
    if (error != nullptr) {
        *error = msg;
    }
}

// 载入 libcuda 并取三个入口。抽出来只为把 detect_device_arch 的 CCN 压回门限内
// （一堆 dlsym 的判空各算一个分支）。
//
// **库句柄故意不 dlclose**：dlclose 到 0 会把驱动库卸掉，之前取到的函数指针
// 立刻失效。进程级多一个引用无所谓（而且 libcuda 通常早被别的模块加载着）。
struct CuApi {
    CuInitFn init = nullptr;
    CuDeviceGetFn device_get = nullptr;
    CuDeviceGetAttributeFn get_attr = nullptr;
};

bool load_cu_api(CuApi* api, std::string* error) {
    void* lib = dlopen("libcuda.so.1", RTLD_NOW | RTLD_LOCAL);
    if (lib == nullptr) {
        set_error(error, "无法加载 libcuda.so.1（本机没有 NVIDIA 驱动？）");
        return false;
    }
    api->init = reinterpret_cast<CuInitFn>(dlsym(lib, "cuInit"));
    api->device_get = reinterpret_cast<CuDeviceGetFn>(dlsym(lib, "cuDeviceGet"));
    api->get_attr = reinterpret_cast<CuDeviceGetAttributeFn>(dlsym(lib, "cuDeviceGetAttribute"));
    if (api->init == nullptr || api->device_get == nullptr || api->get_attr == nullptr) {
        set_error(error, "libcuda.so.1 里找不到 cuInit / cuDeviceGet / cuDeviceGetAttribute");
        return false;
    }
    return true;
}

}  // namespace

std::string detect_device_arch(std::string* error) {
    if (error != nullptr) {
        error->clear();
    }
    CuApi api;
    if (!load_cu_api(&api, error)) {
        return "";
    }
    if (api.init(0) != kCuSuccess) {
        set_error(error, "cuInit 失败（驱动不可用，或已有进程独占设备）");
        return "";
    }
    CuDevice dev = 0;
    if (api.device_get(&dev, 0) != kCuSuccess) {
        set_error(error, "cuDeviceGet(0) 失败（没有可用设备）");
        return "";
    }
    int major = 0;
    int minor = 0;
    if (api.get_attr(&major, kAttrComputeCapMajor, dev) != kCuSuccess ||
        api.get_attr(&minor, kAttrComputeCapMinor, dev) != kCuSuccess) {
        set_error(error, "查询 compute capability 失败");
        return "";
    }
    if (major <= 0) {
        set_error(error, "compute capability 返回非法值");
        return "";
    }
    return "sm_" + std::to_string(major) + std::to_string(minor);
}

bool resolve_arch(std::string* arch, std::string* error) {
    if (arch == nullptr) {
        set_error(error, "internal: arch 为空指针");
        return false;
    }
    if (*arch == "native") {
        std::string probe_error;
        const std::string detected = detect_device_arch(&probe_error);
        if (detected.empty()) {
            // **显式要了 native 就不能静默降级** —— 那正是这次要修的毛病。
            if (error != nullptr) {
                *error = "-arch=native 探测失败：" + probe_error;
            }
            return false;
        }
        *arch = detected;
        return true;
    }
    if (arch->empty()) {
        *arch = "sm_80";
        // 第 ③ 级的提示：B1 要求「回退时打印提示」，但改动前**没有实现**，
        // 于是所有人都在不知情地用 sm_80 编（本轮就是被 coblas 的
        // COBLAS_PROPERTY_COMPILED_SM 查出来的）。提示走 stderr，不影响产物。
        std::fprintf(stderr,
                     "hacc: 未指定 -arch，使用默认 sm_80。"
                     "如需匹配本机设备请加 -arch=native（或显式 -arch=sm_XY）\n");
        return true;
    }
    return true;  // 显式 sm_XY：原样透传，不校验格式（与改动前一致）
}

}  // namespace hacc::support
