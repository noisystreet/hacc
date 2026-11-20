// 三目运算符 `?:`（C35 S-2）。
//
// 锁三件事：
//   1. **两个方向都算对**（`n > 0 ? n : -n` 这类，正负各跑一遍）；
//   2. **短路**：`p ? f() : g()` 只执行被选中的那个分支 —— 用带副作用的设备函数
//      各记一次调用次数来证明。若直译成 `select`，两边都会执行，计数器立刻不对；
//   3. 嵌套三目（分支里再嵌三目，插入点会移动）、float 分支、指针分支。
//
// 期望值**全部硬编码**，不在这里重算一遍同样的表达式 —— 否则内核与校验共享同一个
// 错误假设。PTX 形态由 golden_device_il_to_ptx_ternary_selp 单独断言。
#include <cool/cool_runtime.h>

#include <stdio.h>

// 带副作用的设备函数：只用来数「这个分支到底有没有被执行」。
__device__ int bump(int* p) {
    *p += 1;
    return 7;
}

__global__ void k(int* out, float* fout, int n) {
    out[0] = (n > 0) ? n : -n;  // 1) 基本
    const int a = n;
    const int b = n - 1;
    const int c = n - 2;
    out[1] = (a > b) ? ((b > c) ? b : c) : c;  // 2) 嵌套
    fout[0] = (n > 0) ? 1.5f : -2.5f;          // 3) float 分支

    int then_calls = 0;
    int else_calls = 0;
    out[2] = (n > 0) ? bump(&then_calls) : bump(&else_calls);  // 4) 短路
    out[3] = then_calls;
    out[4] = else_calls;

    int x = 11;
    int y = 22;
    const int* p = (n > 0) ? &x : &y;  // 5) 指针分支
    out[5] = *p;
}

// 一组硬编码期望值。
struct Expect {
    int n;
    int abs_value;
    int nested;
    int then_calls;
    int else_calls;
    int ptr_value;
    float f;
};

static const Expect kExpect[] = {
    {3, 3, 2, 1, 0, 11, 1.5f},
    {-3, 3, -4, 0, 1, 22, -2.5f},
};

static int run_case(const Expect& e, int* d, float* df) {
    k<<<1, 1>>>(d, df, e.n);
    const int sync_err = (int)coolDeviceSynchronize();
    if (sync_err != 0) {
        printf("ternary FAILED: n=%d sync_er=%d\n", e.n, sync_err);
        return 1;
    }
    int got[8] = {0};
    coolMemcpy(got, d, sizeof(got), coolMemcpyDeviceToHost);
    float fv = 0.0f;
    coolMemcpy(&fv, df, sizeof(float), coolMemcpyDeviceToHost);

    int bad = 0;
    /* r 固定是 7（bump 的返回值）；两个方向都一样，差别在计数器。 */
    if (got[0] != e.abs_value) {
        printf("ternary FAILED: n=%d abs got=%d want=%d\n", e.n, got[0], e.abs_value);
        ++bad;
    }
    if (got[1] != e.nested) {
        printf("ternary FAILED: n=%d nested got=%d want=%d\n", e.n, got[1], e.nested);
        ++bad;
    }
    if (got[2] != 7) {
        printf("ternary FAILED: n=%d branch result got=%d want=7\n", e.n, got[2]);
        ++bad;
    }
    if (got[3] != e.then_calls || got[4] != e.else_calls) {
        printf("ternary FAILED: n=%d 短路失效 then=%d else=%d want then=%d else=%d\n", e.n,
               got[3], got[4], e.then_calls, e.else_calls);
        ++bad;
    }
    if (got[5] != e.ptr_value) {
        printf("ternary FAILED: n=%d ptr got=%d want=%d\n", e.n, got[5], e.ptr_value);
        ++bad;
    }
    if (fv != e.f) {
        printf("ternary FAILED: n=%d float got=%.3f want=%.3f\n", e.n, (double)fv, (double)e.f);
        ++bad;
    }
    return bad == 0 ? 0 : 1;
}

int main() {
    int* d = nullptr;
    float* df = nullptr;
    if (coolMalloc((void**)&d, sizeof(int) * 8) != coolSuccess ||
        coolMalloc((void**)&df, sizeof(float)) != coolSuccess) {
        printf("ternary SKIP: 无法分配设备内存（无可用的 CUDA 设备）\n");
        return 77;
    }

    const int case_count = (int)(sizeof(kExpect) / sizeof(kExpect[0]));
    for (int i = 0; i < case_count; i += 1) {
        if (run_case(kExpect[i], d, df) != 0) {
            coolFree(d);
            coolFree(df);
            return 1;
        }
    }

    coolFree(d);
    coolFree(df);
    printf("ternary OK\n");
    return 0;
}
