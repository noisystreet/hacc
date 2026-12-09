// 64 位 / double 原子（2026-12-09）golden/e2e 输入。
//
// 重载集合照抄 CUDA 头（device_atomic_functions / sm_32_ / sm_60_）：
//   atomicAdd(ull) / atomicAdd(double) / atomicExch(ull)
//   atomicMin|Max|And|Or|Xor (ll) 与 (ull) / atomicCAS(ll) 与 (ull)
// **没有 atomicAdd(long long)** —— CUDA 也不提供，别按对称性补。
//
// 断言分四层，每层都为「某个实现走偏时必须变红」而设计：
//   1) 竞争：128 线程并发 atomicAdd(ull)，终值必须等于线程数（非原子实现会丢更新）；
//   2) **宽度**：`atomicAdd(&u, 0x1_0000_0000)` 结果必须保留 2^32 位 ——
//      按 32 位实现的库会把高位截掉变 0；
//   3) **符号语义**（最容易被静默写错的一层，正负各一条）：
//      - `atomicMax(ull)` 喂 0x8000_0000_0000_0000（= 2^63，按有符号是负数）：
//        无符号语义应得 2^63；若错用 `atom.max.s64` 则保持 0；
//      - `atomicMax(ll)` 喂 -1：有符号语义应保持 0；若错用 `atom.max.u64`
//        则得 2^64-1。两条互为正反，任一路径写反必红。
//   4) 返回值：CUDA 约定返回**运算前的旧值**，逐条断言（CAS 不匹配时旧值不变）。
//
// 形态断言（PTX 里必须是 atom.global.{add.u64,max.u64,max.s64,min.u64,min.s64,
// and|or|xor.b64,exch.b64,cas.b64,add.f64}）在 tests/CMakeLists.txt 的
// golden_device_il_to_ptx_atomic64_instr 里，两条一起才叫测过语义。
#include <cool/cool_runtime.h>

#include <stdio.h>

#define NTHREADS 128

__device__ unsigned long long g_cnt = 0ULL;    // 竞争段
__device__ unsigned long long g_wide = 0ULL;   // 宽度段
__device__ unsigned long long g_max_u = 0ULL;  // 无符号 max
__device__ long long g_max_s = 0LL;            // 有符号 max
__device__ unsigned long long g_min_u = 0xFFFFFFFFFFFFFFFFULL;  // 无符号 min
__device__ long long g_min_s = 0LL;                            // 有符号 min
__device__ unsigned long long g_bits = 0ULL;                   // and/or/xor
__device__ unsigned long long g_cas = 0ULL;                    // cas
__device__ unsigned long long g_exch = 0ULL;                   // exch
__device__ double g_sum = 0.0;                                 // double add

__global__ void atomic64_kernel(unsigned long long* out_u, long long* out_s, double* out_d) {
    const int t = threadIdx.x;

    // --- 1) 竞争段：128 线程各 add 1，终值必须等于线程数 ---
    atomicAdd(&g_cnt, 1ULL);
    __syncthreads();

    if (t != 0) {
        return;
    }
    out_u[0] = g_cnt;

    // --- 2) 宽度段：2^32 必须保留（32 位实现会截成 0）---
    out_u[1] = atomicAdd(&g_wide, 0x100000000ULL);  // 旧值 0
    out_u[2] = g_wide;                              // 0x1_0000_0000

    // --- 3a) 无符号 max：喂 2^63（按有符号是负数）---
    out_u[3] = atomicMax(&g_max_u, 0x8000000000000000ULL);  // 旧值 0
    out_u[4] = g_max_u;                                     // 2^63

    // --- 3b) 有符号 max：喂 -1（按无符号是 2^64-1）---
    out_s[0] = atomicMax(&g_max_s, -1LL);  // 旧值 0
    out_s[1] = g_max_s;                    // 0

    // --- 4a) 无符号 min：初值全 1，喂 2^63 ---
    out_u[5] = atomicMin(&g_min_u, 0x8000000000000000ULL);  // 旧值 2^64-1
    out_u[6] = g_min_u;                                     // 2^63

    // --- 4b) 有符号 min：初值 0，喂 -1 ---
    out_s[2] = atomicMin(&g_min_s, -1LL);  // 旧值 0
    out_s[3] = g_min_s;                    // -1

    // --- 5) 位运算（与符号无关，落 .b64）---
    atomicOr(&g_bits, 0x00000000FFFFFFFFULL);
    atomicOr(&g_bits, 0xFFFFFFFF00000000ULL);
    out_u[7] = g_bits;                                     // 0xFFFF_FFFF_FFFF_FFFF
    atomicAnd(&g_bits, 0x00FF00FF00FF00FFULL);
    out_u[8] = g_bits;                                     // 0x00FF_00FF_00FF_00FF
    atomicXor(&g_bits, 0x0F0F0F0F0F0F0F0FULL);
    out_u[9] = g_bits;

    // --- 6) CAS：命中时写入并返回旧值；不命中时旧值不变 ---
    out_u[10] = atomicCAS(&g_cas, 0ULL, 0xDEADBEEFCAFEBABEULL);  // 命中，旧 0
    out_u[11] = g_cas;                                           // 0xDEAD...
    out_u[12] = atomicCAS(&g_cas, 1ULL, 7ULL);                   // 不命中，返回旧值
    out_u[13] = g_cas;                                           // 仍是 0xDEAD...

    // --- 7) exch ---
    out_u[14] = atomicExch(&g_exch, 0x0123456789ABCDEFULL);  // 旧值 0
    out_u[15] = g_exch;                                      // 0x0123...

    // --- 8) double add：只用可精确表示的二进制小数，避免浮点误差干扰断言 ---
    out_d[0] = atomicAdd(&g_sum, 0.5);  // 旧 0.0
    out_d[1] = atomicAdd(&g_sum, 0.25);  // 旧 0.5
    out_d[2] = g_sum;                    // 0.75
}

int main() {
    unsigned long long* d_u = nullptr;
    long long* d_s = nullptr;
    double* d_d = nullptr;
    // 无可用 CUDA 设备时 coolMalloc 失败：返回 77（SKIP 约定）。
    if (coolMalloc((void**)&d_u, sizeof(unsigned long long) * 16) != coolSuccess ||
        coolMalloc((void**)&d_s, sizeof(long long) * 4) != coolSuccess ||
        coolMalloc((void**)&d_d, sizeof(double) * 3) != coolSuccess) {
        printf("atomic64 SKIP: no usable CUDA device\n");
        return 77;
    }

    unsigned long long h_u[16] = {0};
    long long h_s[4] = {0};
    double h_d[3] = {0.0};
    coolMemcpy(d_u, h_u, sizeof(h_u), coolMemcpyHostToDevice);
    coolMemcpy(d_s, h_s, sizeof(h_s), coolMemcpyHostToDevice);
    coolMemcpy(d_d, h_d, sizeof(h_d), coolMemcpyHostToDevice);

    atomic64_kernel<<<1, NTHREADS>>>(d_u, d_s, d_d);
    coolDeviceSynchronize();

    coolMemcpy(h_u, d_u, sizeof(h_u), coolMemcpyDeviceToHost);
    coolMemcpy(h_s, d_s, sizeof(h_s), coolMemcpyDeviceToHost);
    coolMemcpy(h_d, d_d, sizeof(h_d), coolMemcpyDeviceToHost);
    coolFree(d_u);
    coolFree(d_s);
    coolFree(d_d);

    // 期望值在**主机侧**用同样的常量算一遍，不在注释里手算 —— 免得手抄错位还看不出来。
    const unsigned long long want_bits_xor =
        (0x00FF00FF00FF00FFULL & 0xFFFFFFFFFFFFFFFFULL) ^ 0x0F0F0F0F0F0F0F0FULL;

    int failed = 0;
#define CHECK_U(idx, want, what)                                                       \
    do {                                                                               \
        if (h_u[idx] != (want)) {                                                      \
            printf("atomic64 FAILED: %s: got 0x%016llx, want 0x%016llx\n", (what),      \
                   (unsigned long long)h_u[idx], (unsigned long long)(want));           \
            failed = 1;                                                                \
        }                                                                              \
    } while (0)
#define CHECK_S(idx, want, what)                                                       \
    do {                                                                               \
        if (h_s[idx] != (want)) {                                                      \
            printf("atomic64 FAILED: %s: got %lld, want %lld\n", (what),                \
                   (long long)h_s[idx], (long long)(want));                            \
            failed = 1;                                                                \
        }                                                                              \
    } while (0)

    CHECK_U(0, (unsigned long long)NTHREADS, "竞争 add 终值应等于线程数");
    CHECK_U(1, 0ULL, "宽度段 add 返回旧值");
    CHECK_U(2, 0x100000000ULL, "宽度段 add 的 2^32 必须保留（32 位实现会变 0）");
    CHECK_U(3, 0ULL, "无符号 max 返回旧值");
    CHECK_U(4, 0x8000000000000000ULL, "无符号 max 收下 2^63（错用 s64 会保持 0）");
    CHECK_S(0, 0LL, "有符号 max 返回旧值");
    CHECK_S(1, 0LL, "有符号 max 忽略 -1（错用 u64 会得 2^64-1）");
    CHECK_U(5, 0xFFFFFFFFFFFFFFFFULL, "无符号 min 返回旧值");
    CHECK_U(6, 0x8000000000000000ULL, "无符号 min 收下 2^63");
    CHECK_S(2, 0LL, "有符号 min 返回旧值");
    CHECK_S(3, -1LL, "有符号 min 收下 -1");
    CHECK_U(7, 0xFFFFFFFFFFFFFFFFULL, "or 两次后全 1");
    CHECK_U(8, 0x00FF00FF00FF00FFULL, "and 掩码");
    CHECK_U(9, want_bits_xor, "xor 掩码");
    CHECK_U(10, 0ULL, "cas 命中返回旧值");
    CHECK_U(11, 0xDEADBEEFCAFEBABEULL, "cas 命中后生效值");
    CHECK_U(12, 0xDEADBEEFCAFEBABEULL, "cas 不命中返回当前值");
    CHECK_U(13, 0xDEADBEEFCAFEBABEULL, "cas 不命中不得改动");
    CHECK_U(14, 0ULL, "exch 返回旧值");
    CHECK_U(15, 0x0123456789ABCDEFULL, "exch 生效值");

    if (h_d[0] != 0.0 || h_d[1] != 0.5 || h_d[2] != 0.75) {
        printf("atomic64 FAILED: double add: got %f/%f/%f, want 0/0.5/0.75\n", h_d[0], h_d[1],
               h_d[2]);
        failed = 1;
    }

#undef CHECK_U
#undef CHECK_S

    if (failed) {
        return 1;
    }
    printf("atomic64 OK: cnt=%llu wide=0x%llx max_u=0x%llx max_s=%lld sum=%f\n",
           (unsigned long long)h_u[0], (unsigned long long)h_u[2], (unsigned long long)h_u[4],
           (long long)h_s[1], h_d[2]);
    return 0;
}
