#!/bin/sh
# M1 的硬指标：**指令名写坏时，ctxas 必须变红**。
#
# 为什么单独一条：正向「产物 check 通过」只证明不误报，证明不了能抓错。
# 这里在**真实产物**上做一次注入（不手写 PTX，遵守 AGENTS 验证纪律 ③）：
#   把第一条 `ld.param.*` 的基础助记符改成 `lld` → R3 必须报「未知指令 lld」。
#
# 为什么不注入「内建名写错」：那种错在 hacc 侧的**表现**是 PTX 里冒出
# `.extern .func` + `call.uni`（由 ctxas 的 R1 抓，已有单测覆盖）；生产出来的
# 产物本身不会带这个缺陷，所以只能注入等效形态。
#
# 用法：check_ctxas_negative.sh <ctxas 可执行> <源 ptx> <工作目录>
set -u

ctxas=${1:-}
src=${2:-}
work=${3:-}

if [ -z "$ctxas" ] || [ ! -x "$ctxas" ]; then
    echo "SKIP: 未找到 ctxas（工作区第四仓 ../ctxas 未构建），跳过负向注入"
    echo "  补法：cd ../ctxas && make build"
    exit 77
fi

out="$work/ctxas_negative_mnemonic.ptx"
log="$work/ctxas_negative.log"
sed '0,/ld\.param/s//lld.param/' "$src" > "$out"

if "$ctxas" check "$out" >"$log" 2>&1; then
    echo "FAILED: 助记符写坏后 ctxas 仍然返回 0（这道关口是空转的）"
    cat "$log"
    exit 1
fi

if ! grep -q '未知指令 lld' "$log"; then
    echo "FAILED: ctxas 变红了，但不是因为未知指令 —— 断言指向的位置不对"
    cat "$log"
    exit 1
fi

echo "OK: 助记符写坏 → 未知指令 lld（ctxas 抓得住）"
exit 0
