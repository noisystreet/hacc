// SGEMM 寄存器分块（每线程 TM x TN 个输出）—— C28。
//
// 相对 C26 的 tiled 版（每线程 1 个输出）：这里每线程持有 TM*TN 个累加器，
// 内层 k 循环一次读 TM 个 A、TN 个 B，复用成 TM*TN 次乘加。
// 这是 GEMM 性能真正上台阶的一步，也是**唯一需要的手法是「更多寄存器 + 循环展开」**，
// 不依赖任何编译器新特性 —— 靠 C27 的 O2 把内层小循环展开、把 acc[] 提升到寄存器。
//
// 实测（RTX 4060 Laptop，f32 峰值约 15 TFLOPS，N=1024）：
//   naive                  762 GFLOPS   5%
//   寄存器分块 64/4/4      3119 GFLOPS  21%   <- 本文件
//   （128/8/8 反而 2832 —— 64 个累加器 + 寄存器压力，开始 spill）
//
// hacc 侧约束（都是前几轮实测撞出来的）：
//   - __shared__ 不能是二维数组（错误 GEP）→ 一维 + 手算下标
//   - 不支持 ++k → 用 k += 1
//   - 不能 include <time.h> / <stdlib.h>
//
// **配置必须自洽**：blockDim.y * TM == BM 且 blockDim.x * TN == BN。
// 破坏这条不会报错，只会算一部分矩阵然后就「变快」——
// 试 BM=128/TM=4 时报出 5050 GFLOPS 的假数据，靠下面的分散采样点才抓住。

// 寄存器分块 SGEMM spike：每线程 TM x TN 个输出（经典 CUDA 做法）。
//
// 和 C26 的 tiled 版差别：那一版每线程只算 1 个输出，计算/访存比太低；
// 这里每线程持有 TM*TN 个累加器，内层 k 循环里一次读 TM 个 A、TN 个 B，
// 复用成 TM*TN 次乘加 —— 这才是 GEMM 提速的关键。
//
// hacc 侧约束（都是前几轮实测撞出来的）：
//   - __shared__ 不能用二维数组（错误 GEP）→ 全一维 + 手算下标
//   - 不支持 ++k → 用 k += 1
//   - 不能 include <time.h>/<stdlib.h>
// 局部数组 float a_reg[TM] 依赖 O2 把循环展开后提升到寄存器（C27 已开 O2）。
#include <cool/cool_runtime.h>
#include <stdio.h>

#define BM 64
#define BN 64
#define BK 8
#define TM 4
#define TN 4
#define NTHREADS 256

__global__ void sgemm_reg(const float* A, const float* B, float* C, int n) {
    __shared__ float As[BM * BK];
    __shared__ float Bs[BK * BN];

    const int tx = threadIdx.x;
    const int ty = threadIdx.y;
    const int tid = ty * 16 + tx;

    const int row0 = blockIdx.y * BM;
    const int col0 = blockIdx.x * BN;

    float acc[TM * TN];
    for (int i = 0; i < TM * TN; i += 1) {
        acc[i] = 0.0f;
    }

    for (int k0 = 0; k0 < n; k0 += BK) {
        for (int idx = tid; idx < BM * BK; idx += NTHREADS) {
            const int r = idx / BK;
            const int c = idx % BK;
            As[idx] = A[(row0 + r) * n + k0 + c];
        }
        for (int idx = tid; idx < BK * BN; idx += NTHREADS) {
            const int r = idx / BN;
            const int c = idx % BN;
            Bs[idx] = B[(k0 + r) * n + col0 + c];
        }
        __syncthreads();

        for (int k = 0; k < BK; k += 1) {
            float a_reg[TM];
            float b_reg[TN];
            for (int i = 0; i < TM; i += 1) {
                a_reg[i] = As[(ty * TM + i) * BK + k];
            }
            for (int j = 0; j < TN; j += 1) {
                b_reg[j] = Bs[k * BN + tx * TN + j];
            }
            for (int i = 0; i < TM; i += 1) {
                for (int j = 0; j < TN; j += 1) {
                    acc[i * TN + j] += a_reg[i] * b_reg[j];
                }
            }
        }
        __syncthreads();
    }

    for (int i = 0; i < TM; i += 1) {
        for (int j = 0; j < TN; j += 1) {
            C[(row0 + ty * TM + i) * n + col0 + tx * TN + j] = acc[i * TN + j];
        }
    }
}

__global__ void sgemm_naive(const float* A, const float* B, float* C, int n) {
    const int row = blockIdx.y * blockDim.y + threadIdx.y;
    const int col = blockIdx.x * blockDim.x + threadIdx.x;
    if (row < n && col < n) {
        float acc = 0.0f;
        for (int k = 0; k < n; k += 1) {
            acc += A[row * n + k] * B[k * n + col];
        }
        C[row * n + col] = acc;
    }
}

#define N 256
#define REF_ROWS 64

static float hA[N * N];
static float hB[N * N];
static float hRef[N * N];
static float hGot[N * N];

static void fill_inputs() {
    for (int i = 0; i < N * N; i += 1) {
        hA[i] = (float)((i % 17) - 8) * 0.25f;
        hB[i] = (float)((i % 13) - 6) * 0.5f;
    }
}

// 抽查坐标：左上 64x64（完整覆盖第一个 block）+ 四个角与中心的分散点，
// 这样「只算了一部分」这类 bug 不会再被左上角的小窗口掩盖。
#define NSPARSE 8
static int sparse_r[NSPARSE] = {0, 0, N - 1, N - 1, N / 2, N / 2, N / 3, N - 2};
static int sparse_c[NSPARSE] = {0, N - 1, 0, N - 1, N / 2, N / 3, N / 2, N - 1};

static void cpu_gemm() {
    for (int r = 0; r < REF_ROWS; r += 1) {
        for (int c = 0; c < REF_ROWS; c += 1) {
            float acc = 0.0f;
            for (int k = 0; k < N; k += 1) {
                acc += hA[r * N + k] * hB[k * N + c];
            }
            hRef[r * N + c] = acc;
        }
    }
    for (int s = 0; s < NSPARSE; s += 1) {
        const int r = sparse_r[s];
        const int c = sparse_c[s];
        float acc = 0.0f;
        for (int k = 0; k < N; k += 1) {
            acc += hA[r * N + k] * hB[k * N + c];
        }
        hRef[r * N + c] = acc;
    }
}

static int check_one(const char* tag, float tol, int r, int c, int* bad) {
    const int i = r * N + c;
    float d = hGot[i] - hRef[i];
    if (d < 0.0f) {
        d = -d;
    }
    if (d > tol) {
        if (*bad < 3) {
            printf("  %s MISMATCH [%d][%d] got=%.6f want=%.6f\n", tag, r, c, hGot[i], hRef[i]);
        }
        *bad += 1;
    }
    return 0;
}

// 只抽查若干代表点（cpu_gemm 只算了这些点）
static int check_one(const char* tag, float tol, int r, int c, int* bad);

static int check(const char* tag, float tol) {
    int bad = 0;
    for (int r = 0; r < REF_ROWS; r += 1) {
        for (int c = 0; c < REF_ROWS; c += 1) {
            const int i = r * N + c;
            float d = hGot[i] - hRef[i];
            if (d < 0.0f) {
                d = -d;
            }
            if (d > tol) {
                if (bad < 3) {
                    printf("  %s MISMATCH [%d][%d] got=%.6f want=%.6f\n", tag, r, c, hGot[i],
                           hRef[i]);
                }
                bad += 1;
            }
        }
    }
    for (int s = 0; s < NSPARSE; s += 1) {
        check_one(tag, tol, sparse_r[s], sparse_c[s], &bad);
    }
    return bad;
}

int main() {
    fill_inputs();
    cpu_gemm();

    float* dA = 0;
    float* dB = 0;
    float* dC = 0;
    if (coolMalloc((void**)&dA, sizeof(float) * N * N) != coolSuccess ||
        coolMalloc((void**)&dB, sizeof(float) * N * N) != coolSuccess ||
        coolMalloc((void**)&dC, sizeof(float) * N * N) != coolSuccess) {
        printf("sgemmreg SKIP: no usable CUDA device\n");
        return 77;
    }
    coolMemcpy(dA, hA, sizeof(float) * N * N, coolMemcpyHostToDevice);
    coolMemcpy(dB, hB, sizeof(float) * N * N, coolMemcpyHostToDevice);

    const dim3 block(16, 16);
    const dim3 grid(N / BM, N / BN);   // reg: 每 block BM x BN 输出
    const dim3 nblock(16, 16);
    const dim3 ngrid(N / 16, N / 16); /* naive: 每 block 只 16x16 —— 别复用 grid！
                                       * 第一版复用了 grid，naive 只算了左上 1/16，
                                       * 却因 check 只查左上 32x32 而假绿，
                                       * 报出 11.4 TFLOPS 这种不可能的峰值。 */

    sgemm_reg<<<grid, block>>>(dA, dB, dC, N);
    if (coolDeviceSynchronize() != coolSuccess) {
        printf("sgemmreg FAIL: sync after reg\n");
        return 1;
    }
    coolMemcpy(hGot, dC, sizeof(float) * N * N, coolMemcpyDeviceToHost);
    const int bad_reg = check("reg", 1.0f);

    sgemm_naive<<<ngrid, nblock>>>(dA, dB, dC, N);
    if (coolDeviceSynchronize() != coolSuccess) {
        printf("sgemmreg FAIL: sync after naive\n");
        return 1;
    }
    coolMemcpy(hGot, dC, sizeof(float) * N * N, coolMemcpyDeviceToHost);
    const int bad_naive = check("naive", 1.0f);

    const int iters = 20;
    coolEvent_t ev0 = 0;
    coolEvent_t ev1 = 0;
    coolEventCreate(&ev0);
    coolEventCreate(&ev1);

    coolEventRecord(ev0, 0);
    for (int it = 0; it < iters; it += 1) {
        sgemm_reg<<<grid, block>>>(dA, dB, dC, N);
    }
    coolEventRecord(ev1, 0);
    coolEventSynchronize(ev1);
    float ms_reg = 0.0f;
    coolEventElapsedTime(&ms_reg, ev0, ev1);

    coolEventRecord(ev0, 0);
    for (int it = 0; it < iters; it += 1) {
        sgemm_naive<<<ngrid, nblock>>>(dA, dB, dC, N);
    }
    coolEventRecord(ev1, 0);
    coolEventSynchronize(ev1);
    float ms_naive = 0.0f;
    coolEventElapsedTime(&ms_naive, ev0, ev1);

    coolEventDestroy(ev0);
    coolEventDestroy(ev1);
    coolFree(dA);
    coolFree(dB);
    coolFree(dC);

    const float gflop = 2.0f * (float)N * (float)N * (float)N * (float)iters / 1.0e9f;
    printf("sgemmreg N=%d BM=%d TM=%d TN=%d\n", N, BM, TM, TN);
    printf("  reg   : %.3f ms  %.2f GFLOPS  %s (%d bad)\n", ms_reg / (float)iters,
           gflop / (ms_reg / 1000.0f), bad_reg == 0 ? "OK" : "FAIL", bad_reg);
    printf("  naive : %.3f ms  %.2f GFLOPS  %s (%d bad)\n", ms_naive / (float)iters,
           gflop / (ms_naive / 1000.0f), bad_naive == 0 ? "OK" : "FAIL", bad_naive);

    if (bad_reg != 0 || bad_naive != 0) {
        printf("sgemmreg FAIL\n");
        return 1;
    }
    printf("sgemmreg OK\n");
    return 0;
}
