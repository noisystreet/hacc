// FP16 标量：__half + __float2half / __half2float。
//
// 断言分两档：
//   1. **f16 可精确表示的值**（2 的幂、简单分数）→ 往返必须**完全相等**；
//   2. **不可精确表示的值** → 相对误差在 f16 精度内（11 位尾数，约 5e-4）。
// 只做第 2 档的话，一个「根本没截断」的假实现（比如只做了 bitcast 不做转换）
// 也能通过 —— 所以第 1 档的精确相等是必需的。
//
// 另外 `__half` 是 struct（不是 typedef 到 unsigned short），刻意让
// `h + 1.0f` 编译失败，避免静默整数运算；这条由独立的 diag 用例覆盖。
#include <cool/cool_runtime.h>
#include <stdio.h>

#define N 16

__global__ void roundtrip_k(const float* in, float* out, int n) {
    const int i = threadIdx.x;
    if (i < n) {
        const __half h = __float2half(in[i]);
        out[i] = __half2float(h);
    }
}

static float hIn[N];
static float hOut[N];

/* 前 8 个是 f16 可精确表示的（round-trip 必须逐一相等） */
static const float kExact[8] = {1.0f, -1.0f, 0.5f, -0.5f, 2.0f, 0.25f, 1024.0f, -2048.0f};
/* 后 8 个不可精确表示，只要求相对误差 */
static const float kApprox[8] = {0.1f, 0.333333f, 3.14159f, -2.71828f, 1234.5678f, 0.000123f,
                                 65504.0f, 0.0f};

int main() {
    for (int i = 0; i < 8; i += 1) {
        hIn[i] = kExact[i];
        hIn[8 + i] = kApprox[i];
    }

    /* 内存布局必须与 CUDA 的 __half 一致（16 位），否则喂不进 wmma */
    if (sizeof(__half) != 2) {
        printf("half FAIL: sizeof(__half) = %d，期望 2\n", (int)sizeof(__half));
        return 1;
    }

    float* dIn = 0;
    float* dOut = 0;
    if (coolMalloc((void**)&dIn, sizeof(float) * N) != coolSuccess ||
        coolMalloc((void**)&dOut, sizeof(float) * N) != coolSuccess) {
        printf("half SKIP: no usable CUDA device\n");
        return 77;
    }
    coolMemcpy(dIn, hIn, sizeof(float) * N, coolMemcpyHostToDevice);
    roundtrip_k<<<1, N>>>(dIn, dOut, N);
    if (coolDeviceSynchronize() != coolSuccess) {
        printf("half FAIL: kernel sync failed\n");
        return 1;
    }
    coolMemcpy(hOut, dOut, sizeof(float) * N, coolMemcpyDeviceToHost);
    coolFree(dIn);
    coolFree(dOut);

    int bad = 0;
    for (int i = 0; i < 8; i += 1) {
        if (hOut[i] != kExact[i]) {
            printf("half FAIL: exact[%d] in=%.8f out=%.8f（应完全相等）\n", i, kExact[i], hOut[i]);
            bad += 1;
        }
    }
    for (int i = 0; i < 8; i += 1) {
        const float want = kApprox[i];
        const float got = hOut[8 + i];
        if (want == 0.0f) {
            if (got != 0.0f) {
                printf("half FAIL: approx[%d] 0.0 -> %.8f\n", i, got);
                bad += 1;
            }
            continue;
        }
        float rel = (got - want) / want;
        if (rel < 0.0f) {
            rel = -rel;
        }
        /* f16 尾数 11 位 → 相对误差上界约 2^-11 ≈ 4.9e-4，留到 1e-3 余量 */
        if (rel > 1e-3f) {
            printf("half FAIL: approx[%d] in=%.8f out=%.8f rel=%.2e\n", i, want, got, rel);
            bad += 1;
        }
    }

    /* **反向确认：转换必须真的截断。**
     * 上面两条只查「精确值相等」和「误差有上界」—— 若实现退化成
     * 「什么都不做、原样返回 f32」，误差恒为 0，照样全绿。
     * f16 只有 11 位尾数，0.1 这类值**不可能**原样回来，
     * 所以这里要求至少有一个近似值确实变了。 */
    int truncated = 0;
    for (int i = 0; i < 8; i += 1) {
        if (hOut[8 + i] != kApprox[i]) {
            truncated += 1;
        }
    }
    if (truncated == 0) {
        printf("half FAIL: 所有近似值都原样返回 —— 转换没真的截断（假实现）\n");
        return 1;
    }

    if (bad != 0) {
        printf("half FAIL: %d checks\n", bad);
        return 1;
    }
    printf("half OK (truncated %d/8 approx values)\n", truncated);
    return 0;
}
