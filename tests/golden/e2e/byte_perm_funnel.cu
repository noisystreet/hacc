// 字节选择与漏斗移位（C16 补遗）：`__byte_perm` / `__funnelshift_l` / `__funnelshift_r`。
//
// 映射（spike 实测，材料 build/spike_c16/）：
//   __byte_perm    → `prmt.b32`            （llvm.nvvm.prmt，一条指令）
//   __funnelshift_l→ `shf.l.wrap.b32`      （**内联汇编**：llvm.fshl.i32 在 LLVM 19
//   __funnelshift_r→ `shf.r.wrap.b32`       的 NVPTX 后端会被展开成 shl/shr/or 序列）
//
// 锁四件事：
//   1. `__byte_perm` 的 nibble 语义（含 **8..15 的符号扩展**）—— 这是最容易实现错的
//      一半：只取 3 位索引、忘了按 bit7 扩展成 0x00/0xFF，数值就会错而 PTX 形态正常；
//   2. 漏斗移位的**方向**（`_l` 返回高 32 位、`_r` 返回低 32 位），两方向都测；
//   3. **wrap 而不是 clamp**：shift = 32 / 33 这两档在 wrap 下等价于 0 / 1；
//      若实现悄悄用了 `shf.*.clamp`（或自己写了 `min(s,32)`），这两档立刻变红；
//   4. 所有输入（x / y / 选择子 / 移位量）都从**主机传入**，不用字面量 ——
//      否则常量折叠会把 prmt/shf 折成 mov，形态断言就成了空转（AGENTS ④ 的老坑）。
#include <cool/cool_runtime.h>

#include <stdio.h>

__global__ void k(unsigned* bout, const unsigned* sels, int nsel, unsigned* fout,
                  const unsigned* shifts, int nshift, unsigned x, unsigned y) {
    for (int i = 0; i < nsel; i += 1) {
        bout[i] = __byte_perm(x, y, sels[i]);
    }
    for (int i = 0; i < nshift; i += 1) {
        unsigned s = shifts[i];
        fout[2 * i] = __funnelshift_l(x, y, s);
        fout[2 * i + 1] = __funnelshift_r(x, y, s);
    }
}

/* 主机参考实现（独立于设备端：这里是普通 64 位整数运算 + 逐字节选择）。 */
static unsigned ref_byte_perm(unsigned x, unsigned y, unsigned s) {
    const unsigned char bytes[8] = {(unsigned char)(x),         (unsigned char)(x >> 8),
                                    (unsigned char)(x >> 16),   (unsigned char)(x >> 24),
                                    (unsigned char)(y),         (unsigned char)(y >> 8),
                                    (unsigned char)(y >> 16),   (unsigned char)(y >> 24)};
    unsigned r = 0;
    for (int i = 0; i < 4; i += 1) {
        const unsigned nib = (s >> (4 * i)) & 0xFu;
        const unsigned char b = bytes[nib & 7u];
        /* bit3 置位时按该字节的 bit7 符号扩展成 0x00 / 0xFF（PTX prmt 的 8..15 语义）。 */
        const unsigned v = (nib & 8u) ? ((b & 0x80u) ? 0xFFu : 0x00u) : (unsigned)b;
        r |= v << (8 * i);
    }
    return r;
}

static unsigned ref_fshl(unsigned lo, unsigned hi, unsigned s) {
    const unsigned long long v = ((unsigned long long)hi << 32) | lo;
    return (unsigned)((v << (s & 31u)) >> 32);
}

static unsigned ref_fshr(unsigned lo, unsigned hi, unsigned s) {
    const unsigned long long v = ((unsigned long long)hi << 32) | lo;
    return (unsigned)(v >> (s & 31u));
}

int main() {
    const unsigned x = 0x123456F8u; /* byte0 = 0xF8（bit7 置位，用于符号扩展） */
    const unsigned y = 0x89ABCDEFu;
    static const unsigned kSels[] = {0x3210u, 0x7654u, 0x0123u, 0x8888u,
                                     0x9999u, 0x7777u, 0x6420u};
    /* shift 覆盖：0 / 1 / 4 / 16 / 31 / 32 / 33 —— 后两档是 wrap-vs-clamp 的判据。 */
    static const unsigned kShifts[] = {0u, 1u, 4u, 16u, 31u, 32u, 33u};
    const int nsel = (int)(sizeof(kSels) / sizeof(kSels[0]));
    const int nshift = (int)(sizeof(kShifts) / sizeof(kShifts[0]));

    unsigned* dbout = nullptr;
    unsigned* dfout = nullptr;
    unsigned* dsels = nullptr;
    unsigned* dshifts = nullptr;
    const int nf = nshift * 2;
    if (coolMalloc((void**)&dbout, sizeof(unsigned) * (size_t)nsel) != coolSuccess ||
        coolMalloc((void**)&dfout, sizeof(unsigned) * (size_t)nf) != coolSuccess ||
        coolMalloc((void**)&dsels, sizeof(kSels)) != coolSuccess ||
        coolMalloc((void**)&dshifts, sizeof(kShifts)) != coolSuccess) {
        printf("byteperm SKIP: 无法分配设备内存（无可用的 CUDA 设备）\n");
        return 77;
    }
    coolMemcpy(dsels, kSels, sizeof(kSels), coolMemcpyHostToDevice);
    coolMemcpy(dshifts, kShifts, sizeof(kShifts), coolMemcpyHostToDevice);

    k<<<1, 1>>>(dbout, dsels, nsel, dfout, dshifts, nshift, x, y);
    const int sync_err = (int)coolDeviceSynchronize();
    if (sync_err != 0) {
        printf("byteperm FAILED: sync_er=%d\n", sync_err);
        return 1;
    }
    static unsigned hbout[8];
    static unsigned hfout[16];
    coolMemcpy(hbout, dbout, sizeof(unsigned) * (size_t)nsel, coolMemcpyDeviceToHost);
    coolMemcpy(hfout, dfout, sizeof(unsigned) * (size_t)nf, coolMemcpyDeviceToHost);
    coolFree(dbout);
    coolFree(dfout);
    coolFree(dsels);
    coolFree(dshifts);

    /* ---- 手算锚点：独立于上面的参考实现，防止「参考实现也写错」时两边一起绿 ---- */
    int bad = 0;
    static const unsigned kAnchorSel[] = {0x3210u, 0x7654u, 0x0123u, 0x8888u, 0x9999u};
    static const unsigned kAnchorVal[] = {
        0x123456F8u, /* 0x3210：x 原样            */
        0x89ABCDEFu, /* 0x7654：y 原样            */
        0xF8563412u, /* 0x0123：x 字节反转        */
        0xFFFFFFFFu, /* 0x8888：x.byte0 = 0xF8 → FF */
        0x00000000u, /* 0x9999：x.byte1 = 0x56 → 00 */
    };
    for (int i = 0; i < 5; i += 1) {
        const unsigned want = ref_byte_perm(x, y, kAnchorSel[i]);
        if (want != kAnchorVal[i]) {
            printf("byteperm FAILED: 参考实现与手算锚点不符 sel=0x%04X ref=0x%08X want=0x%08X\n",
                   kAnchorSel[i], want, kAnchorVal[i]);
            ++bad;
        }
    }

    /* ---- 设备结果 vs 参考实现（逐项） ---- */
    for (int i = 0; i < nsel; i += 1) {
        const unsigned want = ref_byte_perm(x, y, kSels[i]);
        if (hbout[i] != want) {
            printf("byteperm FAILED: sel=0x%04X got=0x%08X want=0x%08X\n", kSels[i], hbout[i],
                   want);
            ++bad;
        }
    }
    for (int i = 0; i < nshift; i += 1) {
        const unsigned wl = ref_fshl(x, y, kShifts[i]);
        const unsigned wr = ref_fshr(x, y, kShifts[i]);
        if (hfout[2 * i] != wl) {
            printf("byteperm FAILED: funnelshift_l shift=%u got=0x%08X want=0x%08X\n",
                   kShifts[i], hfout[2 * i], wl);
            ++bad;
        }
        if (hfout[2 * i + 1] != wr) {
            printf("byteperm FAILED: funnelshift_r shift=%u got=0x%08X want=0x%08X\n",
                   kShifts[i], hfout[2 * i + 1], wr);
            ++bad;
        }
    }
    /* ---- wrap 语义的显式断言：shift=32 必须等于 shift=0、shift=33 等于 shift=1 ----
     * 参考实现已经按 & 31 算，所以上面逐项比对已覆盖；这里再显式写一遍，
     * 让「实现改成 clamp」时错误信息直接指向 wrap 这件事。 */
    if (hfout[2 * 5] != hfout[0] || hfout[2 * 5 + 1] != hfout[1]) {
        printf("byteperm FAILED: shift=32 与 shift=0 不等价（wrap 语义没实现对）\n");
        ++bad;
    }
    if (hfout[2 * 6] != hfout[2] || hfout[2 * 6 + 1] != hfout[3]) {
        printf("byteperm FAILED: shift=33 与 shift=1 不等价（wrap 语义没实现对）\n");
        ++bad;
    }

    if (bad != 0) {
        return 1;
    }
    printf("byteperm OK\n");
    return 0;
}
