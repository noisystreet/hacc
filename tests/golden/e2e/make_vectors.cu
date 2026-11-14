// 向量构造 make_*（P6 R5）：聚合**值返回**，由 hacc 发射 insertvalue 链，不是函数调用。
//
// 断言的要点：
//   1. 每个分量都按声明顺序落在正确字段上（**顺序错了也编得过**，只有数值能抓）；
//   2. 3 分量类型无 padding（float3 sizeof == 12）：用 sizeof 断言锁住，防止有人
//      「顺手加对齐」把它变成 16 字节 —— 那会破坏按值传参的 ABI；
//   3. 构造出来的值能正常参与运算与写回（不是只能声明不能用的摆设）。
#include <cool/cool_runtime.h>

#include <stdio.h>

#define N 10

// 注意：这里**不用显式强制转换**（`(float)x`）—— hacc 的表达式翻译对某些
// cast 形态会报「不支持的运算符」。改用隐式转换（int 赋给 float 元素），
// 语义等价且覆盖更稳。
__global__ void make_k(float* outf, int* outi, unsigned int* outu, float nf, int n,
                       unsigned int un) {
    const int t = threadIdx.x;
    const float base = nf + t;

    /* 2 / 3 / 4 分量各来一份，分量互不相同，便于抓「字段顺序写反」。 */
    const float2 f2 = make_float2(base, base + 1.0f);
    const float3 f3 = make_float3(base, base + 1.0f, base + 2.0f);
    const float4 f4 = make_float4(base, base + 1.0f, base + 2.0f, base + 3.0f);

    const int2 i2 = make_int2(n, n + 1);
    const int3 i3 = make_int3(n, n + 1, n + 2);
    const int4 i4 = make_int4(n, n + 1, n + 2, n + 3);

    const uint3 u3 = make_uint3(un, un + 1u, un + 2u);
    const uint4 u4 = make_uint4(un, un + 1u, un + 2u, un + 3u);

    /* 构造结果参与运算并写回：x + 2y + 3z + 4w 各自独立可算。 */
    outf[t * 5 + 0] = f2.x + f2.y * 2.0f;
    outf[t * 5 + 1] = f3.x + f3.y * 2.0f + f3.z * 3.0f;
    outf[t * 5 + 2] = f4.x + f4.y * 2.0f + f4.z * 3.0f + f4.w * 4.0f;
    outf[t * 5 + 3] = i2.x + i2.y * 2; /* int → float 隐式转换 */
    outf[t * 5 + 4] = f3.z;

    outi[t * 4 + 0] = i3.x + i3.y * 2 + i3.z * 3;
    outi[t * 4 + 1] = i4.x + i4.y * 2 + i4.z * 3 + i4.w * 4;
    outi[t * 4 + 2] = i4.w;
    outi[t * 4 + 3] = i3.z;

    outu[t * 3 + 0] = u3.x + u3.y * 2u + u3.z * 3u;
    outu[t * 3 + 1] = u4.x + u4.y * 2u + u4.z * 3u + u4.w * 4u;
    outu[t * 3 + 2] = u4.w;
}

int main() {
    float* df = nullptr;
    int* di = nullptr;
    unsigned int* du = nullptr;
    if (coolMalloc((void**)&df, sizeof(float) * N * 5) != coolSuccess ||
        coolMalloc((void**)&di, sizeof(int) * N * 4) != coolSuccess ||
        coolMalloc((void**)&du, sizeof(unsigned int) * N * 3) != coolSuccess) {
        printf("makeVectors SKIP: no usable CUDA device\n");
        return 77;
    }

    /* 3 分量类型必须无 padding（CUDA 语义，size == 3*T）。若有人给它加了对齐，
     * 按值传参与 sizeof 都会漂移 —— 这里是唯一能锁住它的地方。 */
    if (sizeof(float3) != 3 * sizeof(float) || sizeof(int3) != 3 * sizeof(int) ||
        sizeof(uint3) != 3 * sizeof(unsigned int)) {
        printf("makeVectors FAIL: 3 分量类型出现 padding（float3=%zu int3=%zu uint3=%zu）\n",
               sizeof(float3), sizeof(int3), sizeof(uint3));
        return 1;
    }

    const int n = 7;
    const float nf = 7.0f;
    const unsigned int un = 7u;
    make_k<<<1, N>>>(df, di, du, nf, n, un);
    if (coolDeviceSynchronize() != coolSuccess) {
        printf("makeVectors FAIL: kernel sync failed\n");
        return 1;
    }

    float hf[N * 5];
    int hi[N * 4];
    unsigned int hu[N * 3];
    coolMemcpy(hf, df, sizeof(hf), coolMemcpyDeviceToHost);
    coolMemcpy(hi, di, sizeof(hi), coolMemcpyDeviceToHost);
    coolMemcpy(hu, du, sizeof(hu), coolMemcpyDeviceToHost);
    coolFree(df);
    coolFree(di);
    coolFree(du);

    int failed = 0;
    for (int t = 0; t < N; ++t) {
        const float base = (float)(n + t);
        /* 浮点：用 1e-3 容差（整数值的 float 精确，容差只为稳妥） */
        const float want_f[5] = {
            base + (base + 1.0f) * 2.0f, base + (base + 1.0f) * 2.0f + (base + 2.0f) * 3.0f,
            base + (base + 1.0f) * 2.0f + (base + 2.0f) * 3.0f + (base + 3.0f) * 4.0f,
            (float)(n + (n + 1) * 2), base + 2.0f,
        };
        for (int k = 0; k < 5; ++k) {
            const float d = hf[t * 5 + k] - want_f[k];
            if (d > 1e-3f || d < -1e-3f) {
                printf("makeVectors FAIL: t=%d float[%d] = %f, want %f\n", t, k, hf[t * 5 + k],
                       want_f[k]);
                ++failed;
            }
        }
        const int want_i[4] = {n + (n + 1) * 2 + (n + 2) * 3,
                               n + (n + 1) * 2 + (n + 2) * 3 + (n + 3) * 4, n + 3, n + 2};
        for (int k = 0; k < 4; ++k) {
            if (hi[t * 4 + k] != want_i[k]) {
                printf("makeVectors FAIL: t=%d int[%d] = %d, want %d\n", t, k, hi[t * 4 + k],
                       want_i[k]);
                ++failed;
            }
        }
        const unsigned int u = (unsigned int)n;
        const unsigned int want_u[3] = {u + (u + 1u) * 2u + (u + 2u) * 3u,
                                        u + (u + 1u) * 2u + (u + 2u) * 3u + (u + 3u) * 4u, u + 3u};
        for (int k = 0; k < 3; ++k) {
            if (hu[t * 3 + k] != want_u[k]) {
                printf("makeVectors FAIL: t=%d uint[%d] = %u, want %u\n", t, k, hu[t * 3 + k],
                       want_u[k]);
                ++failed;
            }
        }
    }

    if (failed != 0) {
        printf("makeVectors FAIL: %d checks\n", failed);
        return 1;
    }
    printf("makeVectors OK\n");
    return 0;
}
