// cp.async（sm_80+）e2e：三档长度 4 / 8 / 16 + commit/wait 语义。
//
// 为什么三档都要测：PTX 里是三条不同的 intrinsic（`.4` / `.8` / `.16`），
// 选错档会静默拷错字节数（能跑、数值错）。size 写错只有数值能抓。
//
// 为什么必须 commit + wait_prior(0)：cp.async 是**异步**的，不等待就读 shared
// 会拿到未初始化内容 —— 这条用例正是靠「不 wait 就必然错」来证明等待真的生效。
//
// 无可用设备时返回 77（SKIP），与其它 e2e 一致。
#include <cool/cool_runtime.h>
#include <stdio.h>

#define NTHREADS 32
#define SRC_COUNT 224 /* 128 + 64 + 32 */
#define OUT_COUNT 96  /* 32 * 3 */

__global__ void k_cp_async(const float* src, float* out) {
    // 三块 shared，分别走 16B / 8B / 4B 三种 cp.async 宽度。
    __shared__ __attribute__((aligned(16))) float s16[128]; /* 32 线程 x 4 */
    __shared__ __attribute__((aligned(16))) float s8[64];   /* 32 线程 x 2 */
    __shared__ __attribute__((aligned(16))) float s4[32];   /* 32 线程 x 1 */

    const int tid = threadIdx.x;
    __pipeline_memcpy_async(&s16[tid * 4], &src[tid * 4], 16);
    __pipeline_memcpy_async(&s8[tid * 2], &src[128 + tid * 2], 8);
    __pipeline_memcpy_async(&s4[tid], &src[192 + tid], 4);
    __pipeline_commit();
    __pipeline_wait_prior(0);
    __syncthreads();

    out[tid] = s16[tid * 4] + s16[tid * 4 + 1] + s16[tid * 4 + 2] + s16[tid * 4 + 3];
    out[32 + tid] = s8[tid * 2] + s8[tid * 2 + 1];
    out[64 + tid] = s4[tid];
}

int main() {
    // 输入取整数，便于精确比对（f32 能精确表示这些小整数及其和）。
    float h_src[SRC_COUNT];
    for (int i = 0; i < SRC_COUNT; i += 1) {
        h_src[i] = (float)((i % 7) - 3);
    }

    float* d_src = nullptr;
    float* d_out = nullptr;
    if (coolMalloc((void**)&d_src, sizeof(float) * SRC_COUNT) != coolSuccess ||
        coolMalloc((void**)&d_out, sizeof(float) * OUT_COUNT) != coolSuccess) {
        printf("cp_async SKIP: no usable CUDA device\n");
        return 77;
    }
    coolMemcpy(d_src, h_src, sizeof(h_src), coolMemcpyHostToDevice);

    k_cp_async<<<1, NTHREADS>>>(d_src, d_out);
    coolDeviceSynchronize();

    float h_out[OUT_COUNT] = {0.0f};
    coolMemcpy(h_out, d_out, sizeof(h_out), coolMemcpyDeviceToHost);
    coolFree(d_src);
    coolFree(d_out);

    int failed = 0;
    for (int t = 0; t < NTHREADS; t += 1) {
        const float want16 = h_src[t * 4] + h_src[t * 4 + 1] + h_src[t * 4 + 2] + h_src[t * 4 + 3];
        if (h_out[t] != want16) {
            printf("cp_async FAILED: 16B t=%d got %g want %g\n", t, h_out[t], want16);
            failed = 1;
        }
        const float want8 = h_src[128 + t * 2] + h_src[128 + t * 2 + 1];
        if (h_out[32 + t] != want8) {
            printf("cp_async FAILED: 8B t=%d got %g want %g\n", t, h_out[32 + t], want8);
            failed = 1;
        }
        const float want4 = h_src[192 + t];
        if (h_out[64 + t] != want4) {
            printf("cp_async FAILED: 4B t=%d got %g want %g\n", t, h_out[64 + t], want4);
            failed = 1;
        }
    }
    if (failed) {
        return 1;
    }
    printf("cpAsync OK: %d checks\n", 3 * NTHREADS);
    return 0;
}
