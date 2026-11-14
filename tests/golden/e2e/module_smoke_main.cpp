// --emit=module 产物的加载 + 执行验证。
//
// 生成的 .cpp 定义在 `namespace hacc_module_<stem>` 里（这里 stem = module_smoke），
// 暴露 image() 与 kernel_names() 两个函数 —— 完全自包含，只依赖 <stddef.h>，
// 不依赖 hacc 的任何头。这正是「库能静态持有设备映像」的前提。
#include <cool/cool_runtime.h>

#include <cstdio>

namespace hacc_module_module_smoke {
const unsigned char* image(size_t* size);
const char* const* kernel_names(size_t* count);
}  // namespace hacc_module_module_smoke

#define N 32

namespace {

// 生成物必须交出「1 个内核 + 非空 PTX 映像」。
int validate_metadata(const char** out_kernel) {
    size_t count = 0;
    const char* const* names = hacc_module_module_smoke::kernel_names(&count);
    if (count != 1 || names[0] == nullptr) {
        std::printf("module_smoke FAIL: 内核名单为空\n");
        return 1;
    }
    size_t bytes = 0;
    if (hacc_module_module_smoke::image(&bytes) == nullptr || bytes == 0) {
        std::printf("module_smoke FAIL: PTX 映像为空\n");
        return 1;
    }
    std::printf("内核：%s，PTX %zu 字节\n", names[0], bytes);
    *out_kernel = names[0];
    return 0;
}

// 加载 → 取内核 → 跑 add_one → 校验。返回 0 成功、1 失败、77 SKIP。
int run_and_verify(const char* kernel_name) {
    size_t bytes = 0;
    const unsigned char* img = hacc_module_module_smoke::image(&bytes);

    coolModule_t mod = nullptr;
    if (coolModuleLoadData(&mod, img) != coolSuccess) {
        std::printf("module_smoke FAIL: coolModuleLoadData\n");
        return 1;
    }
    coolKernel_t kernel = nullptr;
    if (coolModuleGetFunction(&kernel, mod, kernel_name) != coolSuccess) {
        std::printf("module_smoke FAIL: coolModuleGetFunction\n");
        return 1;
    }

    float* d_buf = nullptr;
    if (coolMalloc(reinterpret_cast<void**>(&d_buf), sizeof(float) * N) != coolSuccess) {
        std::printf("module_smoke SKIP: no usable CUDA device\n");
        return 77;
    }
    float h_buf[N];
    for (int i = 0; i < N; ++i) {
        h_buf[i] = static_cast<float>(i);
    }
    coolMemcpy(d_buf, h_buf, sizeof(h_buf), coolMemcpyHostToDevice);

    int n = N;
    void* args[] = {reinterpret_cast<void*>(&d_buf), reinterpret_cast<void*>(&n)};
    const dim3 grid(1, 1, 1);
    const dim3 block(N, 1, 1);
    if (coolLaunchKernel(kernel, grid, block, args, 0, nullptr) != coolSuccess) {
        std::printf("module_smoke FAIL: coolLaunchKernel\n");
        coolFree(d_buf);
        return 1;
    }
    coolDeviceSynchronize();
    coolMemcpy(h_buf, d_buf, sizeof(h_buf), coolMemcpyDeviceToHost);
    coolFree(d_buf);

    int bad = 0;
    for (int i = 0; i < N; ++i) {
        if (h_buf[i] != static_cast<float>(i) + 1.0f) {
            if (bad < 3) {
                std::printf("  MISS [%d] got %.1f\n", i, static_cast<double>(h_buf[i]));
            }
            bad += 1;
        }
    }
    if (bad != 0) {
        std::printf("module_smoke FAIL: %d/%d\n", bad, N);
        return 1;
    }
    std::printf("module_smoke OK: 内嵌 PTX 加载并执行，%d 个元素\n", N);
    return 0;
}

}  // namespace

int main() {
    const char* kernel_name = nullptr;
    const int meta = validate_metadata(&kernel_name);
    if (meta != 0) {
        return meta;
    }
    return run_and_verify(kernel_name);
}
