#!/bin/sh
# C27：验证 **hacc 端到端确实开了 -O2**。
#
# 为什么需要这条：hacc 此前不做任何 IR 优化，SGEMM 只有峰值 ~5%（C26）。
# 开 O2 后性能明显提升，但「-O2 有没有真传进 coolicc」从外部看不出来 ——
# 第一次实现时就改到了**死代码** build_coolicc_args 上，跑起来毫无异常、
# 只是性能没变，靠对比中间产物才发现。
#
# 判据：同一份 .cu，
#   - 走 coolicc 默认（-O0）产出的 PTX
#   - 走 hacc 端到端（驱动固定传 -O2）产出的 PTX
# 两者必须**不同**。若哪天 -O2 又没传进去，二者会字节相同，这条红。
#
# 注意：脚本**自己生成两份产物**，不依赖其它 ctest 用例留下的文件 ——
# ctest 的 DEPENDS 只保证顺序、不重跑依赖，靠遗留产物会得到假绿
# （第一版就是这么写的，反向验证时没变红）。
#
# 用法：check_opt_level_applied.sh <hacc> <coolfe++> <coolicc> <src.cu> <coolrt_inc> <workdir>
set -eu

hacc_bin="$1"
cpfe_bin="$2"
coolicc_bin="$3"
src_cu="$4"
coolrt_inc="$5"
workdir="$6"

mkdir -p "$workdir"
cil="$workdir/optcheck.cil"
ptx_o0="$workdir/optcheck_o0.ptx"
ptx_hacc="$workdir/optcheck_hacc.ptx"
trap 'rm -f "$cil" "$ptx_o0" "$ptx_hacc"' EXIT

# 1) 两条路径共用的前端产物
"$cpfe_bin" -o "$cil" -I "$coolrt_inc" "$src_cu" >/dev/null 2>&1

# 2) coolicc 默认优化级别（-O0）
"$coolicc_bin" --from-il -o "$ptx_o0" "$cil" >/dev/null 2>&1

# 3) hacc 端到端（驱动负责传 -O2）
"$hacc_bin" "$src_cu" --emit=ptx -o "$ptx_hacc" >/dev/null 2>&1

# 4) 两者必须不同 —— 相同就说明 -O2 没生效
if diff -q "$ptx_o0" "$ptx_hacc" >/dev/null 2>&1; then
    echo "FAIL: hacc 端到端产物与 coolicc -O0 **完全相同** —— -O2 没有生效" >&2
    echo "      检查 src/driver/pipeline.cpp 的 run_device_stage 是否传了 -O2" >&2
    exit 1
fi

echo "OK: hacc 端到端产物与 -O0 不同（-O2 已生效）"
