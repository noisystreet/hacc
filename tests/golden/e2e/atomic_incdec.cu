// C16 补遗 golden/e2e 输入：atomicInc / atomicDec（环形计数器）。
//
// CUDA 语义（都返回**运算前的旧值**）：
//   atomicInc(a, val): *a = (*a >= val) ? 0 : *a + 1
//   atomicDec(a, val): *a = (*a == 0 || *a > val) ? val : *a - 1
//
// 为什么单独成文件、不并进 atomics.cu：这两个算子的实现口径与其它原子**不同** ——
// 不走 atomicrmw。LLVM 19 的 atomicrmw 确实有 uinc_wrap / udec_wrap（语义注释与
// 上面一字不差），但 NVPTX 后端没有对应的指令选择，实测被展开成
// `atom.global.cas.b32` 的重试循环；coolicc 改走 llvm.nvvm.atomic.load.{inc,dec}.32，
// 落单条 `atom.{global,}.{inc,dec}.u32`（实测材料 build/spike_atomic/）。
// 两种形态**数值都对**，差别在高竞争下的开销，所以另有一套形态断言锁住
// （见 tests/CMakeLists.txt 的 atomic_incdec 段）。
//
// 断言分三层：
//   1) 竞争：NTHREADS 线程并发 inc，上界远大于线程数 → 不回绕，终值必须等于线程数；
//      非原子实现会丢更新（终值偏小）。
//   2) 环形边界：单线程连续调用，**返回值与生效值都逐次断言** —— 序列错一位即暴露。
//   3) 判据边界：old == val 时 inc 必须回绕（判据是 `>=` 而非 `>`）。
#include <cool/cool_runtime.h>

#include <stdio.h>

#define NTHREADS 128

__device__ unsigned int g_cnt = 0u;   // 竞争 inc：上界 100000u，远大于线程数
__device__ unsigned int g_ring = 0u;  // 环形 inc：上界 3
__device__ unsigned int g_dec = 5u;   // 环形 dec：下界 5
__device__ unsigned int g_edge = 0u;  // old == val == 0 的判据边界

__global__ void incdec_kernel(unsigned int* out) {
    int t = threadIdx.x;

    // --- 1) 竞争段：128 线程打同一地址，上界 100000 远大于线程数 → 单调递增不回落 ---
    atomicInc(&g_cnt, 100000u);

    __syncthreads();

    if (t == 0) {
        out[0] = g_cnt;

        // --- 2) 环形 inc：初值 0、上界 3 → 生效值 1,2,3,0,1；返回值是旧值 ---
        out[1] = atomicInc(&g_ring, 3u);  // 旧 0 → 存 1
        out[2] = g_ring;                  // 1
        out[3] = atomicInc(&g_ring, 3u);  // 旧 1 → 存 2
        out[4] = atomicInc(&g_ring, 3u);  // 旧 2 → 存 3
        out[5] = atomicInc(&g_ring, 3u);  // 旧 3 >= 3 → 回绕存 0
        out[6] = g_ring;                  // 0
        out[7] = atomicInc(&g_ring, 3u);  // 旧 0 → 存 1

        // --- 3) 环形 dec：初值 5、下界 5 → 4,3,2,1,0，然后 old == 0 写回 val ---
        out[8] = atomicDec(&g_dec, 5u);   // 旧 5 → 存 4
        out[9] = g_dec;                   // 4
        out[10] = atomicDec(&g_dec, 5u);  // 旧 4 → 存 3
        out[11] = atomicDec(&g_dec, 5u);  // 旧 3 → 存 2
        out[12] = atomicDec(&g_dec, 5u);  // 旧 2 → 存 1
        out[13] = atomicDec(&g_dec, 5u);  // 旧 1 → 存 0
        out[14] = atomicDec(&g_dec, 5u);  // 旧 0（== 0）→ 写回 val = 5
        out[15] = g_dec;                  // 5

        // --- 4) 判据边界：old == val == 0。inc 判 `>=`，故 0 回绕成 0（写成 `>` 会得 1）---
        out[16] = atomicInc(&g_edge, 0u);  // 旧 0 → 存 0
        out[17] = g_edge;                  // 0
    }
}

int main() {
    unsigned int* d_out = nullptr;
    // 无可用 CUDA 设备时 coolMalloc 失败：返回 77（SKIP 约定），供测试框架跳过。
    if (coolMalloc((void**)&d_out, sizeof(unsigned int) * 24) != coolSuccess) {
        printf("atomic_incdec SKIP: no usable CUDA device\n");
        return 77;
    }

    unsigned int h_out[24] = {0};
    coolMemcpy(d_out, h_out, sizeof(h_out), coolMemcpyHostToDevice);

    incdec_kernel<<<1, NTHREADS>>>(d_out);
    coolDeviceSynchronize();

    coolMemcpy(h_out, d_out, sizeof(h_out), coolMemcpyDeviceToHost);
    coolFree(d_out);

    // 逐项校验，失败时打印具体项，便于定位是「返回值」还是「生效值」错。
    struct {
        const char* what;
        unsigned int got;
        unsigned int want;
    } checks[] = {
        {"atomicInc 竞争（上界远大于线程数，终值应等于线程数）", h_out[0],
         (unsigned int)NTHREADS},
        {"环形 inc 第 1 次返回旧值", h_out[1], 0u},
        {"环形 inc 第 1 次生效值", h_out[2], 1u},
        {"环形 inc 第 2 次返回旧值", h_out[3], 1u},
        {"环形 inc 第 3 次返回旧值", h_out[4], 2u},
        {"环形 inc 触发回绕（old >= val）返回旧值", h_out[5], 3u},
        {"环形 inc 回绕后生效值", h_out[6], 0u},
        {"环形 inc 回绕后再一次返回旧值", h_out[7], 0u},
        {"环形 dec 第 1 次返回旧值", h_out[8], 5u},
        {"环形 dec 第 1 次生效值", h_out[9], 4u},
        {"环形 dec 第 2 次返回旧值", h_out[10], 4u},
        {"环形 dec 第 3 次返回旧值", h_out[11], 3u},
        {"环形 dec 第 4 次返回旧值", h_out[12], 2u},
        {"环形 dec 第 5 次返回旧值", h_out[13], 1u},
        {"环形 dec old == 0 写回上界时返回旧值", h_out[14], 0u},
        {"环形 dec old == 0 写回上界的生效值", h_out[15], 5u},
        {"old == val == 0 时 inc 必须回绕（判据是 >= 不是 >）返回旧值", h_out[16], 0u},
        {"old == val == 0 时 inc 生效值", h_out[17], 0u},
    };

    int failed = 0;
    for (size_t i = 0; i < sizeof(checks) / sizeof(checks[0]); ++i) {
        if (checks[i].got != checks[i].want) {
            printf("atomic_incdec FAILED: %s: got %u, want %u\n", checks[i].what, checks[i].got,
                   checks[i].want);
            failed = 1;
        }
    }
    if (failed) {
        return 1;
    }
    printf("atomicIncDec OK: cnt=%u ring=%u dec=%u\n", h_out[0], h_out[6], h_out[15]);
    return 0;
}
