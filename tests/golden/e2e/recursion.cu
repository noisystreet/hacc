// 递归设备函数（C11 余项）的现状锁定。
//
// 结论（本机实测，sm_89 / 驱动 595.58）：
//   1. **递归设备函数是可用的**：PTX 里是真 `.func` + `call.uni`（hacc 不做内联），
//      sm_89 的硬件调用栈能执行，浅递归结果正确。
//   2. **深度受 per-thread 调用栈限制**：默认栈只有 1 KiB → 约 30 层以内正常
//      （实测 n=30 OK、n=50 起失败）。调大走 coolrt 的
//      `coolDeviceSetLimit(coolLimitStackSize, …)`（P6 R1 附带，底层
//      `cuCtxSetLimit(CU_LIMIT_STACK_SIZE=0x00, …)`）；实测调到 64 KiB 后 n=200 可通过。
//      本用例第 2 步就是把「调大 → n=50 算对」锁成回归。
//   3. **溢出是可观测的**：`coolDeviceSynchronize` 返回 999（cudaErrorUnknown），
//      结果槽位保持初值。**不崩溃**，但也不算「成功」。
//
// **递归体为什么长这样（踩过的坑，别改回 `n + rec(n-1)`）**：
// hacc 端到端固定 -O2（C27）。纯算术递推 `rec(n) = n + rec(n-1)` 会被 LLVM
// **闭式化成 n(n+1)/2**——PTX 里连 `call.uni` 都没有。此时本用例的数值断言
// 依然全绿，但它已经**完全没测到递归**：把栈设回 1 KiB 也照样通过（实测确认）。
// 因此每层都读一次全局内存，让结果依赖运行时数据、无法被归纳；
// 并由 `golden_device_il_to_ptx_recursion_call` 断言 PTX 里确实有 `call.uni`。
#include <cool/cool_runtime.h>

#include <stdio.h>

// 8 个元素循环使用：既能制造真实的数据依赖，又不必为 n=100000 分配大缓冲。
#define REC_CYCLE 8

__device__ long long rec_sum(const int* v, int mask, int i, int n) {
    if (i >= n) {
        return 0;
    }
    return rec_sum(v, mask, i + 1, n) + (long long)v[i & mask];
}

__global__ void k(long long* out, const int* v, int n) {
    out[0] = rec_sum(v, REC_CYCLE - 1, 0, n);
}

// 期望值：v[] 的 1..REC_CYCLE 循环相加。
static long long expected_sum(int n) {
    /* 一个完整循环的和：1+2+…+REC_CYCLE。**不要写死 36** —— 那样改 REC_CYCLE 就静默算错。 */
    const long long cycle = (long long)REC_CYCLE * (REC_CYCLE + 1) / 2;
    const long long full = (long long)(n / REC_CYCLE) * cycle;
    const int rem = n % REC_CYCLE;
    return full + (long long)rem * (rem + 1) / 2;
}

// 跑一轮；返回 0 = 符合预期。
static int run_case(int n, int expect_ok, const char* tag) {
    long long* d = nullptr;
    int* dv = nullptr;
    if (coolMalloc((void**)&d, sizeof(long long)) != coolSuccess ||
        coolMalloc((void**)&dv, sizeof(int) * REC_CYCLE) != coolSuccess) {
        coolFree(d);
        printf("recursion SKIP: 无法分配设备内存（无可用的 CUDA 设备）\n");
        return 77;
    }

    int hv[REC_CYCLE];
    for (int i = 0; i < REC_CYCLE; ++i) {
        hv[i] = i + 1;
    }
    coolMemcpy(dv, hv, sizeof(int) * REC_CYCLE, coolMemcpyHostToDevice);

    const long long sentinel = -1;
    coolMemcpy(d, &sentinel, sizeof(long long), coolMemcpyHostToDevice);
    k<<<1, 1>>>(d, dv, n);
    const int sync_err = (int)coolDeviceSynchronize();
    long long got = -1;
    coolMemcpy(&got, d, sizeof(long long), coolMemcpyDeviceToHost);
    coolFree(d);
    coolFree(dv);

    const long long want = expected_sum(n);
    const int got_ok = (sync_err == 0 && got == want);
    if (expect_ok) {
        if (!got_ok) {
            printf("recursion FAILED[%s]: n=%d sync_er=%d got=%lld want=%lld\n", tag, n,
                   sync_err, got, want);
            return 1;
        }
        printf("recursion %s: n=%d -> %lld（正确）\n", tag, n, got);
        return 0;
    }
    // 深递归：算对（栈够大）或报错（栈溢出）都算 OK；只有「静默错值」才是缺陷。
    if (sync_err == 0 && got != want) {
        printf("recursion FAILED[%s]: 静默错值 n=%d got=%lld want=%lld\n", tag, n, got, want);
        return 1;
    }
    if (sync_err != 0) {
        printf("recursion %s: n=%d 栈溢出（sync_er=%d）—— 可观测，符合预期\n", tag, n, sync_err);
    } else {
        printf("recursion %s: n=%d -> %lld（本机栈足够大，也符合预期）\n", tag, n, got);
    }
    return 0;
}

int main() {
    // 1) 浅递归：必须算对。这一步同时判定「有没有设备」—— 没设备走 77 SKIP。
    const int shallow = run_case(10, 1, "shallow");
    if (shallow != 0) {
        return shallow;
    }

    // 2) 调大 per-thread 调用栈后，n=50 必须算对。
    //    默认 1 KiB 栈下 n=50 会溢出（KI-4：同步报错、结果保持初值），
    //    所以这一步同时验证两件事：coolrt 的限制接口真的生效，且溢出是可解的。
    size_t stack = 0;
    const coolError_t set_err = coolDeviceSetLimit(coolLimitStackSize, (size_t)(64 * 1024));
    if (set_err == coolErrorUnsupportedLimit) {
        /* 能力缺失 ≠ 递归坏了：按三态口径 SKIP，别报成 FAIL（与 C4 的
         * 「无设备 → 77 / 初始化失败 → 1」同一套判据）。 */
        printf("recursion SKIP: 本设备/驱动不支持 coolLimitStackSize\n");
        return 77;
    }
    if (set_err != coolSuccess) {
        printf("recursion FAILED: coolDeviceSetLimit(coolLimitStackSize) 失败（er=%d）\n",
               (int)set_err);
        return 1;
    }
    if (coolDeviceGetLimit(&stack, coolLimitStackSize) != coolSuccess ||
        stack < (size_t)(64 * 1024)) {
        printf("recursion FAILED: 栈限制未生效（读到 %llu 字节）\n", (unsigned long long)stack);
        return 1;
    }
    const int bigger = run_case(50, 1, "stack-64K");
    if (bigger != 0) {
        return bigger;
    }

    // 3) 极端深递归：要么对、要么报错，不许静默错值。
    if (run_case(100000, 0, "deep") != 0) {
        return 1;
    }
    printf("recursion OK\n");
    return 0;
}
