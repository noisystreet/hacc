// f32 SGEMM：朴素版 vs 共享内存 tiling 版（探路用例，兼作回归）。
//
// **它同时是一份「脚手架能力探针」**：把 SGEMM 写出来就会撞到语言子集的边界。
// 编写过程中实测撞到的三处（都已记入 docs/TODO.md）：
//   1. `++k`（前置自增）不支持 → 用 `k += 1`
//   2. `__shared__ float As[TILE][TILE]`（二维）会生成**错误的 GEP**
//      （`getelementptr [16 x float], [16 x float] %v` —— base 不是指针）→ 必须一维化
//   3. 设备端不能 include <time.h> / <stdlib.h>（EDG 编系统 C++ 头会报错）
//      → 计时用 coolrt 的 event，host 数组用 static 全局
//
// 性能只打印不断言：GFLOPS 与机器强相关，写进断言会变成 flaky。
// f32 SGEMM 探路：朴素版 vs 共享内存 tiling 版。
#include <cool/cool_runtime.h>
#include <stdio.h>

#define TILE 16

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

__global__ void sgemm_tiled(const float* A, const float* B, float* C, int n) {
    // 一维化：hacc 对 __shared__ 的**二维**数组下标会生成错误的 GEP
    // （`getelementptr [16 x float], [16 x float] %v, ...` —— base 不是指针）。
    __shared__ float As[TILE * TILE];
    __shared__ float Bs[TILE * TILE];

    const int tx = threadIdx.x;
    const int ty = threadIdx.y;
    const int row = blockIdx.y * TILE + ty;
    const int col = blockIdx.x * TILE + tx;

    float acc = 0.0f;
    for (int k0 = 0; k0 < n; k0 += TILE) {
        As[ty * TILE + tx] = A[row * n + k0 + tx];
        Bs[ty * TILE + tx] = B[(k0 + ty) * n + col];
        __syncthreads();
        for (int k = 0; k < TILE; k += 1) {
            acc += As[ty * TILE + k] * Bs[k * TILE + tx];
        }
        __syncthreads();
    }
    C[row * n + col] = acc;
}

// ---------------------------------------------------------------------------
// host 侧：数值校验 + 计时。
// 注意**不要 include <time.h>/<stdlib.h>**：hacc 会把 include 带进设备端编译单元，
// 而 EDG 前端编系统 C++ 头会报一堆错（实测 c++config.h 5 处、time.h 1 处）。
// 计时用 coolrt 的 event，host 数组用 static 全局（避免 malloc）。
// ---------------------------------------------------------------------------
#define N 256

static float hA[N * N];
static float hB[N * N];
static float hRef[N * N];
static float hGot[N * N];

static void fill_inputs() {
    for (int i = 0; i < N * N; i += 1) {
        /* 值域小、可整除 → 参考值可用 float 精确比较 */
        hA[i] = (float)((i % 17) - 8) * 0.25f;
        hB[i] = (float)((i % 13) - 6) * 0.5f;
    }
}

#define REF_ROWS N

static void cpu_gemm() {
    /* 只算左上 REF_ROWS x REF_ROWS：全量 1024^3 在 CPU 上太慢，
     * 而抽样足以抓「索引写反 / tiling 边界错」这类 bug。 */
    for (int r = 0; r < REF_ROWS; r += 1) {
        for (int c = 0; c < REF_ROWS; c += 1) {
            float acc = 0.0f;
            for (int k = 0; k < N; k += 1) {
                acc += hA[r * N + k] * hB[k * N + c];
            }
            hRef[r * N + c] = acc;
        }
    }
}

static int check(const char* tag, float tol) {
    int bad = 0;
    /* 按二维坐标走：有效数据在 hRef[r * N + c]，**不是**前 REF_ROWS^2 个线性下标
     * （第一版按线性下标比，idx=32 就开始误报 —— 那是测试自己的 bug）。 */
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
        printf("sgemm SKIP: no usable CUDA device\n");
        return 77;
    }
    coolMemcpy(dA, hA, sizeof(float) * N * N, coolMemcpyHostToDevice);
    coolMemcpy(dB, hB, sizeof(float) * N * N, coolMemcpyHostToDevice);

    const dim3 block(TILE, TILE);
    const dim3 grid(N / TILE, N / TILE);

    /* ---- 正确性：tiled 版 ---- */
    sgemm_tiled<<<grid, block>>>(dA, dB, dC, N);
    if (coolDeviceSynchronize() != coolSuccess) {
        printf("sgemm FAIL: sync after tiled\n");
        return 1;
    }
    coolMemcpy(hGot, dC, sizeof(float) * N * N, coolMemcpyDeviceToHost);
    const int bad_tiled = check("tiled", 1.0f);

    /* ---- 正确性：朴素版（同一次 host 代码路径，交叉验证）---- */
    sgemm_naive<<<grid, block>>>(dA, dB, dC, N);
    if (coolDeviceSynchronize() != coolSuccess) {
        printf("sgemm FAIL: sync after naive\n");
        return 1;
    }
    coolMemcpy(hGot, dC, sizeof(float) * N * N, coolMemcpyDeviceToHost);
    const int bad_naive = check("naive", 1.0f);

    /* ---- 计时 ---- */
    const int iters = 20;
    coolEvent_t ev0 = 0;
    coolEvent_t ev1 = 0;
    coolEventCreate(&ev0);
    coolEventCreate(&ev1);

    coolEventRecord(ev0, 0);
    for (int it = 0; it < iters; it += 1) {
        sgemm_tiled<<<grid, block>>>(dA, dB, dC, N);
    }
    coolEventRecord(ev1, 0);
    coolEventSynchronize(ev1);
    float ms_tiled = 0.0f;
    coolEventElapsedTime(&ms_tiled, ev0, ev1);

    coolEventRecord(ev0, 0);
    for (int it = 0; it < iters; it += 1) {
        sgemm_naive<<<grid, block>>>(dA, dB, dC, N);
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

    /* 每个 iters 跑一次 N^3 的 2*N^3 flop（乘+加），转成 GFLOPS */
    const float gflop = 2.0f * (float)N * (float)N * (float)N * (float)iters / 1.0e9f;
    printf("sgemm N=%d TILE=%d\n", N, TILE);
    printf("  tiled : %.3f ms  %.2f GFLOPS  %s (%d bad)\n", ms_tiled / (float)iters,
           gflop / (ms_tiled / 1000.0f), bad_tiled == 0 ? "OK" : "FAIL", bad_tiled);
    printf("  naive : %.3f ms  %.2f GFLOPS  %s (%d bad)\n", ms_naive / (float)iters,
           gflop / (ms_naive / 1000.0f), bad_naive == 0 ? "OK" : "FAIL", bad_naive);

    if (bad_tiled != 0 || bad_naive != 0) {
        printf("sgemm FAIL\n");
        return 1;
    }
    printf("sgemm OK\n");
    return 0;
}
