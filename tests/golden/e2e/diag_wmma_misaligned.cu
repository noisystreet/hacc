// KI-3 红线 ②：wmma 的 load/store 要求数据指针 32 字节对齐。
//
// 这里是**可证明错位**的写法：aligned(32) 的共享 f16 数组取 `+ 1`，偏移 2 字节，
// 对齐从 32 降到 gcd(32, 2) = 2。以前这种写法能编过、能跑，只有数值错（KI-3 记的
// 第 2 个例子）；现在必须编译期拒绝，并指出源位置。
//
// 反向参照（同一份代码里不该报错的写法）：
//   - `sa` 本身（32 字节对齐）→ 放行；
//   - 偏移 32 字节的整数倍（`sa + 16`，16 个 f16）→ 放行；
//   - 内核参数指针（运行期才知对齐，由调用方保证）→ 放行，见 wmma.cu。
#include <cool/cool_runtime.h>

__global__ void k(float* out) {
    __shared__ __attribute__((aligned(32))) __half sa[256];
    cool_wmma_frag_a fa;
    // 下面这一行是故意的错位：偏移 2 字节，可证明只有 2 字节对齐。
    cool_wmma_load_a_row(&fa, sa + 1);
    out[0] = 1.0f;
}
