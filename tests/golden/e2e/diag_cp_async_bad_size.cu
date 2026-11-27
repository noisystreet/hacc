// 负向诊断：cp.async 的长度只能是 4 / 8 / 16，写 12 必须**编译期报错**。
// 不静默降级成同步拷贝 —— 否则用户以为在异步，实际卡在同步拷贝上，
// 那种「性能假象」比编译错误难查得多。
#include <cool/cool_runtime.h>

__global__ void k_bad_size(const float* src, float* out) {
    __shared__ float s[16];
    __pipeline_memcpy_async(&s[0], &src[0], 12);
    __pipeline_commit();
    __pipeline_wait_prior(0);
    out[0] = s[0];
}
