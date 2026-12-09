// M4.6 边界用例：未覆盖的原子类型 → 编译期报错（fail loud）。
//
// **样本换过一次，原因值得记**：原先拿 `atomicAdd(double*, double)` 当「无匹配重载」的样本，
// 2026-12-09 补上 64 位 / double 原子后它翻绿 —— 实现一个类型就会让「拿它当样本」的负向
// 用例失效，这是常态（C35 踩过两轮），**改样本不是删用例**。现在改用 `short`：
// CUDA 与 coolrt 都不提供 `atomicAdd(short*, short)`，前端因无匹配重载报错，这是期望行为。
//
// 该用例的价值：锁住「类型泛化」不会被悄悄放开 —— 加了头文件声明却没在翻译层实现时，
// 本用例必须失败，提醒补翻译 + 补测试，而不是静默产出错误代码。
#include <cool/cool_runtime.h>

__device__ short g_s = 0;  // CUDA 也没有 atomicAdd(short*) 这类重载

__global__ void bad_atomic_type(int* out) {
    atomicAdd(&g_s, 1);  // 无匹配重载（第 15 行触发诊断）
    out[0] = 1;
}
