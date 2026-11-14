// 设备端断言 `cool_assert(expr)`：失败即 PTX `trap`，host 侧 sync 拿到 launch failure。
//
// **这个用例的核心是第二段**：断言失败时**必须报错**。若它「安静地继续跑」，
// 就等于给内核装了一个假的保险丝 —— 比没有断言更危险（与 KI-1/KI-3/KI-5 同类）。
//
// 为什么不用标准 `assert` / CUDA 的 `__assertfail`：实测在「纯 Driver API + 直接加载
// PTX」这条路径下 `__assertfail` 是**静默空桩**（返回 0、不输出、不报错），
// 详见 hacc 的 build/spike_printf/ 与 docs/TODO.md C22。
//
// 注意：launch failure 在 CUDA 里是 **context 级粘性**错误 —— 断言失败之后同一 context
// 内的后续操作都会继续失败，所以本用例把失败用例放在最后。
#include <cool/cool_runtime.h>

#include <stdio.h>

__global__ void assert_k(int* out, int bad) {
    out[0] = 123;          /* 标记：证明 kernel 确实跑到了这里 */
    cool_assert(bad == 0); /* bad != 0 时 trap */
    out[1] = 456;          /* 断言失败时执行不到这里 */
}

int main() {
    int* d = nullptr;
    if (coolMalloc((void**)&d, sizeof(int) * 2) != coolSuccess) {
        printf("assert FAIL: 设备内存分配失败\n");
        return 77;
    }

    /* ---- 1. 断言通过：必须完全正常 ---- */
    int init[2] = {-1, -1};
    coolMemcpy(d, init, sizeof(init), coolMemcpyHostToDevice);
    assert_k<<<1, 1>>>(d, 0);
    if (coolDeviceSynchronize() != coolSuccess) {
        printf("assert FAIL: 断言通过时同步却失败\n");
        coolFree(d);
        return 1;
    }
    int got[2] = {0, 0};
    coolMemcpy(got, d, sizeof(got), coolMemcpyDeviceToHost);
    if (got[0] != 123 || got[1] != 456) {
        printf("assert FAIL: 通过用例结果 = %d,%d，want 123,456\n", got[0], got[1]);
        coolFree(d);
        return 1;
    }

    /* ---- 2. 断言失败：必须报错（不得静默通过）---- */
    coolMemcpy(d, init, sizeof(init), coolMemcpyHostToDevice);
    assert_k<<<1, 1>>>(d, 1);
    const coolError_t err = coolDeviceSynchronize();
    if (err == coolSuccess) {
        printf("assert FAIL: 断言失败却报成功 —— 静默错值，最坏情况\n");
        coolFree(d);
        return 1;
    }
    /* 不再释放/复用：context 已因 launch failure 进入粘性错误状态。 */
    printf("assert OK（断言失败正确报错，err=%d）\n", (int)err);
    return 0;
}
