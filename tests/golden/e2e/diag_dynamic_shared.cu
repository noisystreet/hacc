// 用例：动态共享内存（extern __shared__）尚未支持 —— 诊断必须**专指**该特性，
// 而不是笼统的「引用了未声明的变量」（后者会把用户引向「变量名拼错」的错误方向）。
//
// 期望：编译失败，stderr 含 "<...>:7: 动态共享内存（extern __shared__ T s[]）尚未支持"。
#include <cool/cool_runtime.h>

extern __shared__ int s_dyn[];

__global__ void k(int* out, int n) {
    const int t = threadIdx.x;
    s_dyn[t] = out[n - 1 - t];
    __syncthreads();
    out[t] = s_dyn[n - 1 - t];
}
