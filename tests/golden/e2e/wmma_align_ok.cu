// KI-3 红线 ②的直接反面：这几种写法**不能**被对齐检查误报。
//
// 对齐检查的口径是「可证明错位才报错」，所以下面三条必须一直放行：
//   1. `sa`：显式 `__attribute__((aligned(32)))` 的共享数组本身；
//   2. `sa + 16`：偏移 16 个 f16 = 32 字节，gcd(32, 32) = 32，仍然对齐；
//   3. `gsrc`：内核参数指针 —— 对齐由调用方保证（CUDA 下全局内存是 256 字节对齐），
//      编译器无从证明，必须放行，否则 wmma.cu 这类「参数直接进 load」的写法会被误杀。
//
// 没有这条用例，把检查写严（例如把指针参数按 8 字节算）也能让负向用例全绿 ——
// 这正是 C20 的教训：正向断言要先证明它不会误伤。
#include <cool/cool_runtime.h>

__global__ void wmma_align_ok(float* out, const __half* gsrc) {
    __shared__ __attribute__((aligned(32))) __half sa[256];
    cool_wmma_frag_a fa;
    cool_wmma_frag_a fb;
    cool_wmma_frag_a fc;
    cool_wmma_load_a_row(&fa, sa);
    cool_wmma_load_a_row(&fb, sa + 16);
    cool_wmma_load_a_row(&fc, gsrc);
    out[0] = 1.0f;
}
