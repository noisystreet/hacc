// P6 R4：warp 原语九条（__shfl_{idx,up,down,xor}_sync / __ballot/__any/__all_sync /
// __syncwarp / __activemask）。
//
// 断言分四类：
//   1. shfl_down 做 warp reduce：**逐 lane** 的部分和由 host 侧模拟同一棵归约树给出；
//      lane0 另外硬断言 == 528（完整归约和，可手算，也是 plan 的验收口径）。
//   2. idx / up / xor 三条各取一个**结构上不同**的形态（反转 / 前移 / 异或配对），
//      期望都能直接算出来。
//   3. ballot / any / all 的掩码与布尔值；activemask 全活跃应为 0xffffffff。
//   4. **反向验证**：错 delta 的结果必须与正确归约值**不相等** —— 否则「怎么实现都相等」
//      也能一片绿。
//
// 两个 warp（64 线程）顺带验证 warp 间互不干扰：lane 用 threadIdx.x & 31。
//
// 操作数一律依赖主机传入的 base：字面量会被常量折叠，PTX 里可能根本不出现
// shfl/vote 指令，golden 形态断言就成了空转（int_builtins 踩过这个坑）。
#include <cool/cool_runtime.h>

#include <stdio.h>

#define FULL 0xffffffffu
#define NTHREADS 64 /* 2 个 warp */
#define OUT_PER_LANE 10

__global__ void warp_k(int* out, int base) {
    const unsigned int lane = threadIdx.x & 31u;
    const int v = base + (int)lane;

    /* 两个重载都编过即可（数值上无副作用）。 */
    __syncwarp();
    __syncwarp(FULL);

    /* 标准 shfl_down 归约树：lane i 最终拿到某个部分和（只有 lane0 是完整和）。 */
    int sum = v;
    sum += __shfl_down_sync(FULL, sum, 16);
    sum += __shfl_down_sync(FULL, sum, 8);
    sum += __shfl_down_sync(FULL, sum, 4);
    sum += __shfl_down_sync(FULL, sum, 2);
    sum += __shfl_down_sync(FULL, sum, 1);

    /* 错法参照：只做一步且 delta 传 15（正确应为 16）。 */
    const int wrong = v + __shfl_down_sync(FULL, v, 15);

    /* idx：lane i 取 lane (31-i) 的 v → 整个 warp 反转。 */
    const int reversed = __shfl_sync(FULL, v, 31 - (int)lane);

    /* up：lane i 取 lane i-1；lane0 越界 → 取自身。 */
    const int upv = __shfl_up_sync(FULL, v, 1);

    /* xor(1)：lane i 与 lane i^1 配对。 */
    const int xorv = __shfl_xor_sync(FULL, v, 1);

    const unsigned int evens = __ballot_sync(FULL, (v & 1) == 0);
    /* any 与 all 用**同一个谓词**，这样两者结果必然不同（any=1、all=0）——
     * 否则把它们实现互换也抓不到（any(v>16)=1 与 all(v>0)=1 恰好都是 1）。 */
    const int anyv = __any_sync(FULL, v > 16);
    const int allv = __all_sync(FULL, v > 16);
    const unsigned int amask = __activemask();

    const int at = threadIdx.x * OUT_PER_LANE;
    out[at + 0] = sum;
    out[at + 1] = wrong;
    out[at + 2] = (int)evens;
    out[at + 3] = (int)lane;
    out[at + 4] = reversed;
    out[at + 5] = upv;
    out[at + 6] = xorv;
    out[at + 7] = anyv;
    out[at + 8] = allv;
    out[at + 9] = (int)amask;
}

/* host 侧模拟同一棵 shfl_down 归约树，得到逐 lane 的期望值。
 *
 * **不能用「Σ_{k=lane..31}」这种后缀和公式**：.down 树里只有 lane0 会累到完整和，
 * 其它 lane 得到的是「按 delta 位模式可达」的子集。第一版测试就这么算错，表现为
 * warp0 lane1 期望 527、实际 320 —— **实现是对的、期望是错的**。
 *
 * 越界（lane + delta > 31）时 PTX 返回自身，与 CUDA 一致，模拟里照此处理。 */
static void simulate_down(int base, int out_sim[NTHREADS]) {
    int cur[NTHREADS];
    for (int i = 0; i < NTHREADS; ++i) {
        cur[i] = base + (i & 31);
    }
    for (int d = 16; d >= 1; d /= 2) {
        int next[NTHREADS];
        for (int i = 0; i < NTHREADS; ++i) {
            const int lane = i & 31;
            const int src = lane + d;
            next[i] = cur[i] + ((src <= 31) ? cur[(i - lane) + src] : cur[i]);
        }
        for (int i = 0; i < NTHREADS; ++i) {
            cur[i] = next[i];
        }
    }
    for (int i = 0; i < NTHREADS; ++i) {
        out_sim[i] = cur[i];
    }
}

/* 逐 lane 检查 shfl 的三种形态 + vote 系 + activemask。返回失败条数。 */
static int check_extended(int base, const int* h) {
    const int want_any = 1; /* v = base..base+31 中至少一个 > 16 */
    const int want_all = 0; /* 但不是全部 > 16（v 从 base 起，前段不满足） */
    int failed = 0;

    for (int i = 0; i < NTHREADS; ++i) {
        const int lane = i & 31;
        const int at = i * OUT_PER_LANE;
        const int v = base + lane;

        const int want_idx = base + (31 - lane);
        const int want_up = (lane == 0) ? v : base + (lane - 1); /* 越界取自身 */
        const int want_xor = base + (lane ^ 1);

        if (h[at + 4] != want_idx) {
            printf("warpShfl FAIL: lane%d shfl_idx = %d, want %d\n", i, h[at + 4], want_idx);
            ++failed;
        }
        if (h[at + 5] != want_up) {
            printf("warpShfl FAIL: lane%d shfl_up = %d, want %d\n", i, h[at + 5], want_up);
            ++failed;
        }
        if (h[at + 6] != want_xor) {
            printf("warpShfl FAIL: lane%d shfl_xor = %d, want %d\n", i, h[at + 6], want_xor);
            ++failed;
        }
        if (h[at + 7] != want_any) {
            printf("warpShfl FAIL: lane%d any = %d, want %d\n", i, h[at + 7], want_any);
            ++failed;
        }
        if (h[at + 8] != want_all) {
            printf("warpShfl FAIL: lane%d all = %d, want %d\n", i, h[at + 8], want_all);
            ++failed;
        }
        if ((unsigned int)h[at + 9] != FULL) {
            printf("warpShfl FAIL: lane%d activemask = 0x%08X, want 0x%08X\n", i,
                   (unsigned int)h[at + 9], FULL);
            ++failed;
        }
    }
    return failed;
}

int main() {
    int* d_out = nullptr;
    if (coolMalloc((void**)&d_out, sizeof(int) * NTHREADS * OUT_PER_LANE) != coolSuccess) {
        printf("warpShfl SKIP: no usable CUDA device\n");
        return 77;
    }

    const int base = 1; /* 主机传入：保证 v 不是编译期常量 */
    warp_k<<<1, NTHREADS>>>(d_out, base);
    if (coolDeviceSynchronize() != coolSuccess) {
        printf("warpShfl FAIL: kernel sync failed\n");
        coolFree(d_out);
        return 1;
    }

    int h[NTHREADS * OUT_PER_LANE];
    coolMemcpy(h, d_out, sizeof(h), coolMemcpyDeviceToHost);
    coolFree(d_out);

    /* 期望值由 host 模拟归约树给出（见 simulate_down 的说明）。 */
    int wantSum[NTHREADS];
    simulate_down(base, wantSum);

    /* 两个 warp 的 v 相同（都是 base + lane），故 ballot 掩码也相同；这同时验证
     * 「warp 间互不干扰」：若实现跨 warp 串了，warp1 的掩码/求和会混进 warp0 的值。 */
    unsigned int wantMask = 0;
    for (int lane = 0; lane < 32; ++lane) {
        if (((base + lane) & 1) == 0) {
            wantMask |= (1u << lane);
        }
    }
    const int wantWrong = base + (base + 15); /* lane0 的错 delta 结果 */

    int failed = 0;
    for (int i = 0; i < NTHREADS; ++i) {
        const int at = i * OUT_PER_LANE;
        if (h[at + 0] != wantSum[i]) {
            printf("warpShfl FAIL: lane%d sum = %d, want %d\n", i, h[at + 0], wantSum[i]);
            ++failed;
        }
        if (h[at + 3] != (i & 31)) {
            printf("warpShfl FAIL: 线程%d lane 标识 = %d, want %d（warp 边界串了）\n", i,
                   h[at + 3], i & 31);
            ++failed;
        }
    }

    /* lane0 必须等于完整归约和（唯一能直接手算的值，也是 plan 的验收口径）。 */
    if (h[0] != 528) {
        printf("warpShfl FAIL: lane0 归约和 = %d, want 528\n", h[0]);
        ++failed;
    }

    failed += check_extended(base, h);

    for (int w = 0; w < 2; ++w) {
        const int at0 = (w * 32) * OUT_PER_LANE;
        /* 反向验证：错 delta 的结果必须与正确归约值不同 */
        if (h[at0 + 1] != wantWrong) {
            printf("warpShfl FAIL: warp%d 错 delta 结果 = %d, want %d\n", w, h[at0 + 1], wantWrong);
            ++failed;
        }
        if (h[at0 + 1] == h[at0 + 0]) {
            printf("warpShfl FAIL: warp%d 错 delta 与正确归约值相同（断言无区分力）\n", w);
            ++failed;
        }
        /* ballot 掩码 */
        const unsigned int gotMask = (unsigned int)h[at0 + 2];
        if (gotMask != wantMask) {
            printf("warpShfl FAIL: warp%d ballot = 0x%08X, want 0x%08X\n", w, gotMask, wantMask);
            ++failed;
        }
    }

    if (failed != 0) {
        printf("warpShfl FAIL: %d checks\n", failed);
        return 1;
    }
    printf("warpShfl OK\n");
    return 0;
}
