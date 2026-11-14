// FP16 矩阵乘：__half + wmma（C30）。
//
// 验证的是**整条链路**：设备端 `__float2half` 把 f32 转成 f16 → shared →
// `cool_wmma_load_*` → m16n16k16 mma（f16×f16→f32）→ f32 输出。
// 之前的 `wmma_e2e.cu` 用 unsigned short 位模式表准备数据，那是在没有 __half
// 时的权宜；这个用例走的是真实写法。
//
// **输入只用 2 的幂 / 简单值**：f16 内精确、f32 累加无舍入，CPU 参考可期望
// **完全一致**（实测 worst diff = 0）。这是能抓「A/B 传反、fragment 错位」的
// 前提 —— 换个"精度友好"的值域，这类结构性错误会被容差吃掉。
//
// **已知限制（见 docs/TODO.md C30）**：shared 的对齐目前是 `.align 8`，
// 而 wmma 要 **32 字节**。这里靠「shared 段基址 + 各数组大小恰为 32 的倍数」
// 达成，改布局就可能失配，而且只表现为数值错。`__attribute__((aligned(32)))`
// 目前**未生效**（EDG 没把它放到 a_type::alignment 上）。
//
// 三条红线（hacc 不设防，这里主动遵守）：
//   1. mma 是 warp 级语义，32 个 lane 必须一致执行到调用点 —— 不放进 if；
//   2. load/store 的缓冲要 32 字节对齐；
//   3. 顺序固定 D = A×B + C，A row-major、B col-major。

#include <cool/cool_runtime.h>
#include <stdio.h>

#define M 16
#define N 16
#define K 16

__global__ void mma_kernel(const float* a, const float* b, float* d) {
    // __shared__ 必须在内核内（hacc 明确禁止文件作用域）。
    // 32 字节对齐：wmma 的 load/store 用 PTX `.aligned` 变体，对齐不足会得到
    // 错误的 fragment，而且只在数值上表现。
    __shared__ __attribute__((aligned(32))) __half sa[M * K];
    __shared__ __attribute__((aligned(32))) __half sb[K * N];
    __shared__ __attribute__((aligned(32))) float sc[M * N];
    __shared__ __attribute__((aligned(32))) float sd[M * N];
    const int tid = threadIdx.x;

    for (int idx = tid; idx < M * K; idx += 32) {
        sa[idx] = __float2half(a[idx]);
    }
    /* B 按 col-major：b[j*K + k] = B[k][j] */
    for (int idx = tid; idx < K * N; idx += 32) {
        const int j = idx / K;
        const int k = idx % K;
        sb[idx] = __float2half(b[k * N + j]);
    }
    for (int idx = tid; idx < M * N; idx += 32) {
        sc[idx] = 0.0f;
    }
    __syncthreads();

    cool_wmma_frag_a fa;
    cool_wmma_frag_b fb;
    cool_wmma_frag_c fc;
    cool_wmma_frag_d fd;
    cool_wmma_load_a_row(&fa, sa);
    cool_wmma_load_b_col(&fb, sb);
    cool_wmma_load_c_row(&fc, sc);
    cool_wmma_mma(&fd, &fa, &fb, &fc);
    cool_wmma_store_d_row(sd, &fd);

    __syncthreads();
    for (int idx = tid; idx < M * N; idx += 32) {
        d[idx] = sd[idx];
    }
}

static float hA[M * K];
static float hB[K * N];
static float hD[M * N];
static double hRef[M * N];

int main() {
    /* 2 的幂 / 简单值：f16 内精确、f32 累加无舍入 → 可与 CPU 参考**完全一致**。
     * 这是能抓「A/B 传反、fragment 错位」这类结构性错误的前提。 */
    for (int i = 0; i < M * K; i += 1) {
        hA[i] = ((float)(i % 4) - 1.0f) * 0.5f; /* -0.5, 0, 0.5, 1.0 */
    }
    for (int i = 0; i < K * N; i += 1) {
        hB[i] = (float)(i % 3) - 1.0f; /* -1, 0, 1 */
    }
    for (int i = 0; i < M; i += 1) {
        for (int j = 0; j < N; j += 1) {
            double acc = 0.0;
            for (int k = 0; k < K; k += 1) {
                acc += (double)hA[i * K + k] * (double)hB[k * N + j];
            }
            hRef[i * N + j] = acc;
        }
    }

    float* d_a = 0;
    float* d_b = 0;
    float* d_d = 0;
    if (coolMalloc((void**)&d_a, sizeof(float) * M * K) != coolSuccess ||
        coolMalloc((void**)&d_b, sizeof(float) * K * N) != coolSuccess ||
        coolMalloc((void**)&d_d, sizeof(float) * M * N) != coolSuccess) {
        printf("wmmahalf SKIP: no usable CUDA device\n");
        return 77;
    }
    coolMemcpy(d_a, hA, sizeof(hA), coolMemcpyHostToDevice);
    coolMemcpy(d_b, hB, sizeof(hB), coolMemcpyHostToDevice);
    mma_kernel<<<1, 32>>>(d_a, d_b, d_d);
    if (coolDeviceSynchronize() != coolSuccess) {
        printf("wmmahalf FAIL: sync\n");
        return 1;
    }
    coolMemcpy(hD, d_d, sizeof(hD), coolMemcpyDeviceToHost);

    int bad = 0;
    double worst = 0.0;
    for (int i = 0; i < M * N; i += 1) {
        double diff = (double)hD[i] - hRef[i];
        if (diff < 0.0) {
            diff = -diff;
        }
        if (diff > worst) {
            worst = diff;
        }
        if (diff > 1e-6) {
            if (bad < 3) {
                printf("  FAIL d[%d] got %.6f want %.6f\n", i, (double)hD[i], hRef[i]);
            }
            bad += 1;
        }
    }
    coolFree(d_a);
    coolFree(d_b);
    coolFree(d_d);

    if (bad != 0) {
        printf("wmmahalf FAIL: %d/%d (worst %g)\n", bad, M * N, worst);
        return 1;
    }
    printf("wmmahalf OK: %d elements (worst %g)\n", M * N, worst);
    return 0;
}
