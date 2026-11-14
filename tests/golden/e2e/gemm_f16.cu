// FP16 GEMM：多 tile + K 循环累加（C32）。
//
// 结构：每个 block = 1 warp（32 线程）算一个 16x16 输出 tile，
// grid = (N/16, M/16)；K 维按 16 步循环，累加进同一个 fragment。
//
// **为什么 A/B 要先过 shared**：wmma 的 load 没有 ldm 参数（hacc 的内建签名是
// `(frag, src)`），隐含假设源是**紧密的 16x16 块**。而原矩阵的行跨度是 K/N，
// 不是 16，所以必须用 shared 组装成紧密块。这也是真实 GEMM 的写法。
//
// **累加怎么写**：四个 fragment 结构体名不同是**刻意的**（编译期抓 A/B/C/D 传反），
// 所以不能 `fc = fd`（类型不同）。这里把 fd 显式 cast 成 frag_c 传进去做 in-place
// 累加：`cool_wmma_mma(&fd, &fa, &fb, (cool_wmma_frag_c*)&fd)`。
//
// **性能**（RTX 4060 Laptop）：合并修好之后 1024³ 实测 **3228 GFLOPS**，
// 与 f32 寄存器分块版（3226）持平。修之前只有 2021 ——
// 差别全在 B 的访问模式（见下面「线程映射」那段注释）。
// 再往上要走多 warp 协作的 block tiling，那是下一步。详见 docs/TODO.md C32/C33。


//
// 结构：每个 block = 1 warp（32 线程），算一个 16x16 输出 tile；
// grid = (N/16, M/16)。K 维按 16 步循环，累加进同一个 fragment。
//
// **为什么 A/B 要先过 shared 再 wmma load**：wmma 的 load 没有 ldm 参数
// （hacc 的内建签名是 `(frag, src)`），隐含假设源是**紧密的 16x16 块**。
// 而原矩阵的行跨度是 K/N，不是 16。所以必须先用 shared 组装成紧密块。
// 这也是真实 GEMM 的写法。
#include <cool/cool_runtime.h>
#include <stdio.h>

#define M 64
#define N 64
#define K 64
#define TILE 16

__global__ void gemm_f16_kernel(const float* a, const float* b, float* d) {
    // 每块：A tile 16x16 f16、B tile 16x16 f16、C 零块、D 输出块。
    // 32 字节对齐是 wmma load/store 的硬要求（C31 已让 aligned 生效）。
    __shared__ __attribute__((aligned(32))) __half sa[TILE * TILE];
    __shared__ __attribute__((aligned(32))) __half sb[TILE * TILE];
    __shared__ __attribute__((aligned(32))) float sc[TILE * TILE];
    __shared__ __attribute__((aligned(32))) float sd[TILE * TILE];

    const int tid = threadIdx.x;
    const int tile_row = blockIdx.y * TILE;
    const int tile_col = blockIdx.x * TILE;

    // C 初始为零块
    for (int idx = tid; idx < TILE * TILE; idx += 32) {
        sc[idx] = 0.0f;
    }
    __syncthreads();

    cool_wmma_frag_a fa;
    cool_wmma_frag_b fb;
    cool_wmma_frag_c fc;
    cool_wmma_frag_d fd;

    cool_wmma_load_c_row(&fc, sc);

    for (int k0 = 0; k0 < K; k0 += TILE) {
        // A tile：sa[i*16 + kk] = A[tile_row+i][k0+kk]
        for (int idx = tid; idx < TILE * TILE; idx += 32) {
            const int i = idx / TILE;
            const int kk = idx % TILE;
            sa[idx] = __float2half(a[(tile_row + i) * K + k0 + kk]);
        }
        // B tile（col-major）：sb[j*16 + kk] = B[k0+kk][tile_col+j]
        //
        // **线程映射按「全局连续」定**：idx 递增时让 j 递增，32 个 lane 同时读
        // `b[(k0+kk)*N + tile_col + j]` 就是连续地址 → 一条 128B 事务覆盖整行。
        // 反过来写（j = idx/TILE, kk = idx%TILE，lane 之间跳 N 个元素）每个 sector
        // 只用到 2~4 字节。
        //
        // 实测（1024³）：非合并 2021 → 合并 **3228 GFLOPS（+60%）**；
        // 尺寸越大差距越大（256³ 只 +16%），印证「大矩阵下 coalescing 是主杠杆」
        // —— arXiv 2608.10103 的 Table XII 用同一个变体测到 3.1× 差距。
        // 代价是写 shared 变成跨步（bank conflict），但 shared 带宽比 DRAM 高一个
        // 数量级，这个交换明确划算。
        for (int idx = tid; idx < TILE * TILE; idx += 32) {
            const int kk = idx / TILE;
            const int j = idx % TILE;
            sb[j * TILE + kk] = __float2half(b[(k0 + kk) * N + (tile_col + j)]);
        }
        __syncthreads();

        cool_wmma_load_a_row(&fa, sa);
        cool_wmma_load_b_col(&fb, sb);
        // 累加：把 fd 同时当作 c 传进去（in-place）。
        // 四个 fragment 结构体名不同是**刻意的**（编译期抓 A/B/C/D 传反），
        // 所以不能 `fc = fd`（类型不同），只能显式指针 cast 成 frag_c。
        if (k0 == 0) {
            cool_wmma_mma(&fd, &fa, &fb, &fc);
        } else {
            cool_wmma_mma(&fd, &fa, &fb, (cool_wmma_frag_c*)&fd);
        }
        __syncthreads();
    }

    cool_wmma_store_d_row(sd, &fd);
    __syncthreads();
    for (int idx = tid; idx < TILE * TILE; idx += 32) {
        const int i = idx / TILE;
        const int j = idx % TILE;
        d[(tile_row + i) * N + (tile_col + j)] = sd[idx];
    }
}

static float hA[M * K];
static float hB[K * N];
static float hD[M * N];
static double hRef[M * N];

int main() {
    /* 2 的幂 / 简单值：f16 内精确，f32 累加无舍入 → 可与 CPU 参考完全一致 */
    for (int i = 0; i < M * K; i += 1) {
        hA[i] = ((float)(i % 4) - 1.0f) * 0.5f;
    }
    for (int i = 0; i < K * N; i += 1) {
        hB[i] = (float)(i % 3) - 1.0f;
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
        printf("gemmf16 SKIP: no usable CUDA device\n");
        return 77;
    }
    coolMemcpy(d_a, hA, sizeof(hA), coolMemcpyHostToDevice);
    coolMemcpy(d_b, hB, sizeof(hB), coolMemcpyHostToDevice);

    const dim3 block(32, 1, 1);
    const dim3 grid(N / TILE, M / TILE, 1);
    gemm_f16_kernel<<<grid, block>>>(d_a, d_b, d_d);
    if (coolDeviceSynchronize() != coolSuccess) {
        printf("gemmf16 FAIL: sync\n");
        return 1;
    }
    coolMemcpy(hD, d_d, sizeof(hD), coolMemcpyDeviceToHost);

    /* ---- 性能 ---- */
    const int iters = 100;
    coolEvent_t ev0 = 0;
    coolEvent_t ev1 = 0;
    coolEventCreate(&ev0);
    coolEventCreate(&ev1);
    coolEventRecord(ev0, 0);
    for (int it = 0; it < iters; it += 1) {
        gemm_f16_kernel<<<grid, block>>>(d_a, d_b, d_d);
    }
    coolEventRecord(ev1, 0);
    coolEventSynchronize(ev1);
    float ms = 0.0f;
    coolEventElapsedTime(&ms, ev0, ev1);
    coolEventDestroy(ev0);
    coolEventDestroy(ev1);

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
            if (bad < 5) {
                printf("  FAIL d[%d] got %.6f want %.6f\n", i, (double)hD[i], hRef[i]);
            }
            bad += 1;
        }
    }
    coolFree(d_a);
    coolFree(d_b);
    coolFree(d_d);

    if (bad != 0) {
        printf("gemmf16 FAIL: %d/%d (worst %g)\n", bad, M * N, worst);
        return 1;
    }
    /* 2*M*N*K flop per iteration */
    const float gflop = 2.0f * (float)M * (float)N * (float)K * (float)iters / 1.0e9f;
    printf("gemmf16 OK: %dx%dx%d, %d elements (worst %g)\n", M, N, K, M * N, worst);
    printf("  perf: %.3f ms/iter  %.2f GFLOPS\n", ms / (float)iters, gflop / (ms / 1000.0f));
    return 0;
}
