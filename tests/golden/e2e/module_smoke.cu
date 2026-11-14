// --emit=module 的 e2e 测试源：一个最小的内核 + 无 main。
//
// 这个文件存在的意义就是「纯 kernel 库」的形态 —— 没有 `<<<>>>` 调用点、
// 没有 main。旧路径（--emit=exe）对它会生成**空的** stub，库拿不到 PTX；
// --emit=module 改为从 PTX 的 .visible .entry 取内核名单，因此不受影响。
#include <cool/cool_runtime.h>

__global__ void add_one(float* out, int n) {
    const int i = threadIdx.x;
    if (i < n) {
        out[i] = out[i] + 1.0f;
    }
}
