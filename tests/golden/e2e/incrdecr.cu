// 自增/自减四种形态（C35 S-3）：`i++` `++i` `i--` `--i`。
//
// 锁四件事：
//   1. **前置 = 新值、后置 = 旧值** —— 最容易写反的地方，两个方向都要有；
//   2. **指针按元素步进**，不是按字节（若按 1 字节，解引用取到的就是垃圾）；
//   3. **带副作用的左值只求值一次**（`a[j++] = 5` 之后 j 必须是 1，不能是 2）；
//   4. 浮点也走同一路径（±1.0，不是整数加减）。
//
// 期望值全部硬编码，不在校验里重算同样的表达式。
// 注意**不能**在这里用 `p - out` 验证指针步进：本用例写成时指针相减尚未支持；
// C35 S-5 落地后 ptr_diff.cu 已用「距离」正面覆盖它，这里仍保留解引用的写法。
#include <cool/cool_runtime.h>

#include <stdio.h>

__global__ void k(int* out, float* fout, int n) {
    int i = n;
    out[0] = i++;  // 旧值
    out[1] = i;    // 已 +1
    out[2] = ++i;  // 新值
    out[3] = i--;  // 旧值
    out[4] = --i;  // 新值

    float f = (float)n;  // 数据依赖内核参数，避免常量折叠（C23/C26 的老坑）
    fout[0] = f++;       // 原值
    fout[1] = f;         // 已 +1
    fout[2] = ++f;       // 新值

    int buf[3];
    buf[0] = n;
    buf[1] = n + 1;
    buf[2] = n + 2;
    int* p = buf;
    out[5] = *p;  // n
    p++;
    out[6] = *p;  // n+1
    ++p;
    out[7] = *p;  // n+2
    p--;
    out[8] = *p;  // n+1
    --p;
    out[9] = *p;  // n

    int a[3];
    a[0] = 0;
    a[1] = 0;
    a[2] = 0;
    int j = 0;
    a[j++] = 5;
    out[10] = a[0];
    out[11] = j;
}

int main() {
    int* d = nullptr;
    float* df = nullptr;
    if (coolMalloc((void**)&d, sizeof(int) * 12) != coolSuccess ||
        coolMalloc((void**)&df, sizeof(float) * 4) != coolSuccess) {
        printf("incrdecr SKIP: 无法分配设备内存（无可用的 CUDA 设备）\n");
        return 77;
    }
    int host[12] = {0};
    float hf[4] = {0};
    coolMemcpy(d, host, sizeof(host), coolMemcpyHostToDevice);
    coolMemcpy(df, hf, sizeof(hf), coolMemcpyHostToDevice);

    /* n = 7：后置/前置的期望值由 7 推出，硬编码在下面的表里。 */
    k<<<1, 1>>>(d, df, 7);
    const int sync_err = (int)coolDeviceSynchronize();
    if (sync_err != 0) {
        printf("incrdecr FAILED: sync_er=%d\n", sync_err);
        coolFree(d);
        coolFree(df);
        return 1;
    }
    coolMemcpy(host, d, sizeof(host), coolMemcpyDeviceToHost);
    coolMemcpy(hf, df, sizeof(hf), coolMemcpyDeviceToHost);
    coolFree(d);
    coolFree(df);

    static const int kWantInt[5] = {7, 8, 9, 9, 7};      /* 后置旧值 / 后置新值 / 前置新值 … */
    static const int kWantPtr[5] = {7, 8, 9, 8, 7};      /* 元素步进：n, n+1, n+2, n+1, n */
    static const float kWantF[3] = {7.0f, 8.0f, 9.0f};   /* 同样由 n=7 推出 */
    int bad = 0;
    for (int i = 0; i < 5; i += 1) {
        if (host[i] != kWantInt[i]) {
            printf("incrdecr FAILED: int[%d] got=%d want=%d\n", i, host[i], kWantInt[i]);
            ++bad;
        }
        if (host[5 + i] != kWantPtr[i]) {
            printf("incrdecr FAILED: ptr[%d] got=%d want=%d\n", i, host[5 + i], kWantPtr[i]);
            ++bad;
        }
    }
    if (host[10] != 5 || host[11] != 1) {
        printf("incrdecr FAILED: a[j++]=5 之后 a[0]=%d j=%d（want 5 / 1）\n", host[10], host[11]);
        ++bad;
    }
    if (hf[0] != kWantF[0] || hf[1] != kWantF[1] || hf[2] != kWantF[2]) {
        printf("incrdecr FAILED: float got=%.2f %.2f %.2f（want %.2f %.2f %.2f）\n", (double)hf[0],
               (double)hf[1], (double)hf[2], (double)kWantF[0], (double)kWantF[1],
               (double)kWantF[2]);
        ++bad;
    }

    if (bad != 0) {
        return 1;
    }
    printf("incrdecr OK\n");
    return 0;
}
