// 动态共享内存（`extern __shared__ T s[]`）：长度在**启动时**由第三个 <<<>>> 参数决定。
//
// 用例重点不是「能编过」，而是：
//   1. **同一份 kernel 用两种不同 sharedMem 跑**（n=64 / n=128）都要算对 —— 这才证明
//      长度是运行期决定的。若实现把大小写死（比如 IR 里用了 [1 x T]），小用例可能侥幸
//      通过，大用例就会越界。
//   2. 逆序搬运的数据逐元素对上（数值断言）。
//
// 注意 `<<<>>>` 的第三个参数是**字节数**（n * sizeof(int)），不是元素个数。
//
// 已知限制（不在本用例覆盖范围）：sharedMem 传得比实际需要小是**未定义行为**，
// 驱动不检查、越界不报错 —— 与 CUDA 一致。
#include <cool/cool_runtime.h>

#include <stdio.h>

#define N_SMALL 64
#define N_LARGE 128

/* 文件作用域的 extern __shared__ 是合法 CUDA 写法：它指向「启动时分配的那块」。
 * 静态写法 `__shared__ int s[N];` 放在文件作用域则是非法的（CUDA 只允许内核内）。 */
extern __shared__ int s_dyn[];

__global__ void reverse_k(const int* src, int* dst, int n) {
    const int t = threadIdx.x;
    s_dyn[t] = src[n - 1 - t]; /* 共享内存里存逆序 */
    __syncthreads();
    dst[t] = s_dyn[t]; /* 顺序读回 → dst 是 src 的逆序 */
}

static int run_case(int n, const char* label) {
    const size_t bytes = sizeof(int) * (size_t)n;
    int* d_src = nullptr;
    int* d_dst = nullptr;
    if (coolMalloc((void**)&d_src, bytes) != coolSuccess ||
        coolMalloc((void**)&d_dst, bytes) != coolSuccess) {
        printf("dynShared FAIL: %s 设备内存分配失败\n", label);
        return 1;
    }

    int host[N_LARGE];
    for (int i = 0; i < n; ++i) {
        host[i] = i * 3 + 1;
    }
    coolMemcpy(d_src, host, bytes, coolMemcpyHostToDevice);
    /* 先把目标填成哨兵：实现若只写了一半，剩余位置不会被误判成「恰好正确」。 */
    coolMemset(d_dst, 0xFF, bytes);

    /* 第三个启动参数 = 动态共享内存字节数 */
    reverse_k<<<1, n, bytes>>>(d_src, d_dst, n);
    if (coolDeviceSynchronize() != coolSuccess) {
        printf("dynShared FAIL: %s 内核同步失败\n", label);
        coolFree(d_src);
        coolFree(d_dst);
        return 1;
    }

    int got[N_LARGE];
    coolMemcpy(got, d_dst, bytes, coolMemcpyDeviceToHost);
    coolFree(d_src);
    coolFree(d_dst);

    int failed = 0;
    for (int i = 0; i < n; ++i) {
        if (got[i] != host[n - 1 - i]) {
            printf("dynShared FAIL: %s dst[%d] = %d, want %d\n", label, i, got[i], host[n - 1 - i]);
            ++failed;
        }
    }
    return failed;
}

int main() {
    int* probe = nullptr;
    if (coolMalloc((void**)&probe, sizeof(int)) != coolSuccess) {
        printf("dynShared SKIP: no usable CUDA device\n");
        return 77;
    }
    coolFree(probe);

    int failed = 0;
    failed += run_case(N_SMALL, "n=64");
    failed += run_case(N_LARGE, "n=128");

    if (failed != 0) {
        printf("dynShared FAIL: %d checks\n", failed);
        return 1;
    }
    printf("dynShared OK\n");
    return 0;
}
