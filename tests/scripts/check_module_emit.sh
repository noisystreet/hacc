#!/bin/sh
# --emit=module 的完整验证：生成 → 自包含性检查 → 独立编译 → 加载执行。
#
# 为什么需要这个功能（见 agent_space/coblas-hacc-gaps.md 缺口 1）：
# 旧路径（--emit=exe）的桩只为**有 `<<<>>>` 调用点**的 kernel 生成，内核名单来自
# 源码改写器的启动点扫描。纯 kernel 库既没有启动调用、也没有 main，
# 拿到的是空 stub —— 库无法静态持有设备映像。
# --emit=module 改从 PTX 的 `.visible .entry` 取名单，与源码里有没有调用点无关。
#
# 这条用例同时锁两件事：
#   1. 形态：生成物含命名空间 / PTX 数组 / 内核名单，且**不依赖 hacc 的头**；
#   2. 数值：那份内嵌 PTX 真的能加载、能启动、算得对。
#
# 用法：check_module_emit.sh <hacc> <src.cu> <main.cpp> <coolrt_root> <workdir>
set -eu

hacc_bin="$1"
src_cu="$2"
main_cpp="$3"
coolrt_root="$4"
workdir="$5"

mkdir -p "$workdir"
gen="$workdir/module_smoke_gen.cpp"
exe="$workdir/module_smoke"
trap 'rm -f "$gen" "$exe"' EXIT

# ---- 1. 生成 ----
if ! "$hacc_bin" "$src_cu" --emit=module -o "$gen" >"$workdir/gen.log" 2>&1; then
    echo "FAIL: hacc --emit=module 失败" >&2
    cat "$workdir/gen.log" >&2
    exit 1
fi

# ---- 2. 形态断言 ----
# 命名空间按 stem 派生（module_smoke → hacc_module_module_smoke）。
if ! grep -q 'namespace hacc_module_module_smoke' "$gen"; then
    echo "FAIL: 生成物缺少命名空间 hacc_module_module_smoke" >&2
    exit 1
fi
if ! grep -q 'kImage\[\]' "$gen"; then
    echo "FAIL: 生成物缺少 PTX 字节数组" >&2
    exit 1
fi
if ! grep -q '"add_one"' "$gen"; then
    echo "FAIL: 生成物缺少内核名单（期望含 add_one）" >&2
    exit 1
fi
# **自包含性**：库编它时不该需要 hacc 的任何头。
if grep -q '#include "hacc\|#include <hacc' "$gen"; then
    echo "FAIL: 生成物引用了 hacc 的头 —— 不自包含" >&2
    exit 1
fi

# ---- 3. 独立编译 + 链接 ----
if ! g++ -std=c++20 -Wall -Wextra -Werror \
        -I "$coolrt_root/include" \
        "$main_cpp" "$gen" \
        "$coolrt_root/build/libcoolrt_static.a" -lcuda \
        -o "$exe" 2>"$workdir/build.log"; then
    echo "FAIL: 生成物编译/链接失败" >&2
    cat "$workdir/build.log" >&2
    exit 1
fi

# ---- 4. 加载执行（无设备时 77 = SKIP）----
exec "$exe"
