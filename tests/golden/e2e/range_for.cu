// range-based for（C35 S-4）。
//
// IL 里的形态与「一个 handler + 表里一行」的预期完全不同：EDG 已把语义降成
//   { auto&& __range = init; auto __begin = begin-expr; auto __end = end-expr;
//     for (; __begin != __end; ++__begin) { v = *__begin; body } }
// 但 __range/__begin/__end 与迭代变量**都没有对应的 stmt_decl / stmt_init**，
// 只有变量自己挂的 dynamic-init；__range 的类型还是 `int (&)[N]`（引用）。
// 本用例就是用来钉住这四处在后端被正确物化。
//
// 锁五件事：
//   1. 局部数组：迭代次数与求和都对（迭代变量每轮必须重新 = *__begin）；
//   2. **`__shared__` 数组**：__range 是引用且指向 addrspace(3)，与 generic 槽位之间
//      需要一次显式转换 —— 漏了就编不过或取到错地址；
//   3. 浮点元素（4 字节）也走同一路径，不按字节步进；
//   4. 迭代变量每轮都被覆盖（`last` 必须是最后一个元素，不能一直是第一个）；
//   5. 循环体里的普通语句（含 `+=`）在携带 range-for 结构时照常翻译。
//
// 期望值由 n=7 手推并硬编码在 main 的表里，不在校验里重算同一个表达式。
#include <cool/cool_runtime.h>

#include <stdio.h>

__global__ void k(int* out, int n) {
    int a[3];
    a[0] = n;
    a[1] = n + 1;
    a[2] = n + 2;

    // 1. 局部数组求和。
    int s = 0;
    for (int v : a) {
        s += v;
    }
    out[0] = s;  // 3n + 3

    // 2. 迭代次数 + 迭代变量确实每轮更新（只测和不出来，last 才能）。
    int cnt = 0;
    int last = 0;
    for (int v : a) {
        cnt += 1;
        last = v;
    }
    out[1] = cnt;   // 3
    out[2] = last;  // n + 2

    // 3. __shared__ 数组：跨线程共享 + 引用指向 addrspace(3)。
    __shared__ int sh[4];
    const int t = threadIdx.x;
    if (t < 4) {
        sh[t] = n + t * 10;
    }
    __syncthreads();
    int shs = 0;
    for (int v : sh) {
        shs += v;
    }
    out[3] = shs;  // 4n + 60

    // 4. 浮点元素，步进按元素而不是字节。
    float f[2];
    f[0] = (float)n;
    f[1] = (float)n * 2.0f;
    float fs = 0.0f;
    for (float v : f) {
        fs += v;
    }
    out[4] = (int)fs;  // 3n
}

int main() {
    int* d = nullptr;
    if (coolMalloc((void**)&d, sizeof(int) * 8) != coolSuccess) {
        printf("rangefor SKIP: 无法分配设备内存（无可用的 CUDA 设备）\n");
        return 77;
    }
    int host[8] = {0};
    coolMemcpy(d, host, sizeof(host), coolMemcpyHostToDevice);

    /* n = 7：下面的期望值全部由它推出。 */
    k<<<1, 32>>>(d, 7);
    const int sync_err = (int)coolDeviceSynchronize();
    if (sync_err != 0) {
        printf("rangefor FAILED: sync_er=%d\n", sync_err);
        coolFree(d);
        return 1;
    }
    coolMemcpy(host, d, sizeof(host), coolMemcpyDeviceToHost);
    coolFree(d);

    static const int kWant[5] = {
        24,  /* 3n + 3：局部数组求和 */
        3,   /* 迭代次数 */
        9,   /* last = n + 2（若迭代变量不更新会是 7） */
        88,  /* 4n + 60：__shared__ 数组求和 */
        21,  /* 3n：浮点数组求和 */
    };
    int bad = 0;
    for (int i = 0; i < 5; i += 1) {
        if (host[i] != kWant[i]) {
            printf("rangefor FAILED: out[%d] got=%d want=%d\n", i, host[i], kWant[i]);
            ++bad;
        }
    }
    if (bad != 0) {
        return 1;
    }
    printf("rangefor OK\n");
    return 0;
}
