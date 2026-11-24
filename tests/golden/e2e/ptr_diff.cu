// 指针相减（`p - q`，C35 S-5）：EDG 的节点是 eok_pdiff。
//
// 锁四件事：
//   1. 结果是**元素个数**，不是字节差 —— 若漏掉「除以元素大小」，`float*` 那组
//      会返回 4n。这条**只有数值断言能抓**：形态上 sub 还是 sub（见文末说明）；
//   2. 负数方向正确（`p - q` 与 `q - p` 互为相反数，别把操作数顺序弄反）；
//   3. 被减的两个指针来自同一个基址、距离由内核参数 n 决定（不是字面量），
//      避免常量折叠把整条依赖链折掉（C23/C26 的老坑）；
//   4. 顺带回归指针比较：`p > q` / `p == q` 走 icmp，与相减共用同一套地址值。
//
// 期望值由 n=7 手推并硬编码在 main 的表里，不在校验里重算同一个表达式。
#include <cool/cool_runtime.h>

#include <stdio.h>

__global__ void k(int* out, long long* lout, int* ibuf, float* fbuf, int n) {
    // 1. 整型：距离 n 个元素。
    int* p = ibuf + n;
    out[0] = (int)(p - ibuf);  //  n
    int* q = ibuf + 1;
    out[1] = (int)(q - p);   //  1 - n（负数方向，别写成 p - q）
    out[2] = (int)(ibuf - p);  // -n

    // 2. 浮点元素 4 字节：漏掉「除以元素大小」会得到 4n。
    float* fp = fbuf + n;
    out[3] = (int)(fp - fbuf);  // n

    // 3. 结果参与后续算术，证明它是真值而不是被折叠掉的常量。
    out[4] = (int)(p - ibuf) * 2;  // 2n

    // 4. **64 位**结果：上面的 out[] 是 int，存之前已截断到 32 位 —— 逻辑右移也能
    //    「碰巧对」（负数的高位补 1 会被截掉）。存进 long long 才真正要求除法的
    //    符号语义，实测 -O2 下 i32 版本折成 `shr.u64`、i64 版本必须另有偏置修正。
    lout[0] = p - ibuf;   //  n
    lout[1] = ibuf - p;   // -n

    // 5. 指针比较（icmp 对指针合法，PTX 落到 64 位 setp）。
    out[5] = (p > ibuf) ? 1 : 0;
    out[6] = (p == ibuf + n) ? 1 : 0;
}

int main() {
    int* d = nullptr;
    long long* dl = nullptr;
    int* dibuf = nullptr;
    float* dfbuf = nullptr;
    if (coolMalloc((void**)&d, sizeof(int) * 8) != coolSuccess ||
        coolMalloc((void**)&dl, sizeof(long long) * 4) != coolSuccess ||
        coolMalloc((void**)&dibuf, sizeof(int) * 8) != coolSuccess ||
        coolMalloc((void**)&dfbuf, sizeof(float) * 8) != coolSuccess) {
        printf("ptrdiff SKIP: 无法分配设备内存（无可用的 CUDA 设备）\n");
        return 77;
    }
    int host[8] = {0};
    coolMemcpy(d, host, sizeof(host), coolMemcpyHostToDevice);

    /* n = 7：下面表里的期望值全部由它推出。 */
    k<<<1, 1>>>(d, dl, dibuf, dfbuf, 7);
    const int sync_err = (int)coolDeviceSynchronize();
    if (sync_err != 0) {
        printf("ptrdiff FAILED: sync_er=%d\n", sync_err);
        coolFree(d);
        coolFree(dl);
        coolFree(dibuf);
        coolFree(dfbuf);
        return 1;
    }
    long long lhost[4] = {0, 0, 0, 0};
    coolMemcpy(lhost, dl, sizeof(lhost), coolMemcpyDeviceToHost);
    coolMemcpy(host, d, sizeof(host), coolMemcpyDeviceToHost);
    coolFree(d);
    coolFree(dl);
    coolFree(dibuf);
    coolFree(dfbuf);

    static const int kWant[7] = {
        7,   /* p - ibuf      = n */
        -6,  /* q - p         = 1 - n */
        -7,  /* ibuf - p      = -n */
        7,   /* fp - fbuf     = n（漏除法这里会是 28） */
        14,  /* (p - ibuf) * 2 = 2n */
        1,   /* p > ibuf */
        1,   /* p == ibuf + n */
    };
    int bad = 0;
    for (int i = 0; i < 7; i += 1) {
        if (host[i] != kWant[i]) {
            printf("ptrdiff FAILED: out[%d] got=%d want=%d\n", i, host[i], kWant[i]);
            ++bad;
        }
    }
    /* 64 位那两条：不能被截断到 32 位才碰巧对（见内核里的注释 4）。 */
    if (lhost[0] != 7 || lhost[1] != -7) {
        printf("ptrdiff FAILED: long long 组 got=%lld,%lld want=7,-7（符号语义错了）\n",
               lhost[0], lhost[1]);
        ++bad;
    }
    if (bad != 0) {
        return 1;
    }
    printf("ptrdiff OK\n");
    return 0;
}

// 形态断言的边界（写在用例里，免得后来者以为它被覆盖了）：
// 「除以元素大小」这一步经 -O2 会被折成移位/乘法序列，PTX 文本里没有稳定可断言的
// 单条指令；因此 golden 只锁 `sub.s64`（证明 ptrtoint 相减真的发生了），
// 缩放正确性**完全由上面的数值断言承担** —— 与 C18 成员偏移同一类情形。
