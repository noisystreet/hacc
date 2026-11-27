# 开发环境前置与排查（Dev Environment）

> 用途：记录**环境层面**的前置条件与踩过的坑，以及「只有真机能抓到」的缺陷教训。
> 与 [known-issues.md](known-issues.md) 的分工：那里记**未修复的行为缺陷**；本文件记**环境问题与已修缺陷的经验**。
>
> 来源：M4 阶段交接文档（handoff，已废弃删除）的 §3.1 / §5.3，内容经复核后迁入仓库。

---

## 1. CUDA 可用性（`nvidia_uvm`）—— 踩过的坑

**`nvidia-smi` 正常 ≠ CUDA 可用。** 本机曾出现：`nvidia-smi` 显示 RTX 4060 / 8188 MiB / 44C 一切正常，
但 `libcuda` 的 `cuInit(0)` 返回 **999 `CUDA_ERROR_UNKNOWN`**、`cuDeviceGetCount` 为 0，
于是所有 GPU e2e 打印 `SKIP: no usable CUDA device` 返回 77 —— ctest 记为 **Skipped，看起来像"全绿"**。

根因：**`nvidia_uvm` 内核模块未加载**。`nvidia-smi` 走 NVML（`/dev/nvidiactl`），**完全不碰 uvm**，
所以它在容器里怎么跑都不会把 uvm 拉起来（实测：跑完整 `nvidia-smi` 后 `lsmod` 仍无 uvm）。

**诊断顺序（照抄，别只看 nvidia-smi）**：

```sh
lsmod | grep nvidia_uvm                 # 应有 nvidia_uvm 一行
ls -l /dev/nvidia-uvm                   # 应有 crw-rw-rw- 510,0（major 可能是别的值）
grep -i uvm /proc/devices               # 应显示 "510 nvidia-uvm"
# 三者齐备后再看 cuInit（必须 0）：
python3 -c 'import ctypes;l=ctypes.CDLL("libcuda.so.1");print(l.cuInit(0))'
```

**修复只能在宿主机**：

```sh
sudo modprobe nvidia_uvm     # 模块文件：/lib/modules/<ver>/updates/dkms/nvidia-uvm.ko.xz
```

**为什么容器内救不了自己**（本机实测 `CapEff: 0000000000000000`、`NoNewPrivs: 1`）：

- `sudo` 被 `no_new_privs` 阻断（`/etc/sudo.conf` 还属于 uid 65534，是容器注入的）；
- `/usr/bin/nvidia-modprobe` 虽是 `-rwsr-xr-x`（setuid root），同一标志让提权失效，实跑**退出码 1**；
- 容器内 `mknod /dev/nvidia-uvm` 也不行：无 `CAP_MKNOD`，且模块没加载就没有 major 可注册。

宿主机加载后，容器内**可能需要重启容器**才能看到新设备节点（节点通常由 nvidia-container-toolkit
在启动时注入，需 `--gpus all` 或 `NVIDIA_DRIVER_CAPABILITIES=compute,utility`）。
**本机实测：宿主机 `modprobe` 后容器内直接可见，无需重启。**

### 1.1 C4 之后：假绿已收敛，但诊断流程仍然有效

上面的「SKIP 显绿」是 **C4 之前**的语义。C4（`gpu_state` 探针 + `make check-strict`，见
[CHANGELOG](../CHANGELOG.md)）之后：

- 设备节点在、但初始化失败 → **FAIL（1）**，不再静默 SKIP；
- 连设备节点都没有 → 仍是 77（SKIP），但打印醒目 WARNING；
- `make check` 末尾汇总 SKIP 数量；`make check-strict` 把「有 SKIP」直接判失败。

所以现在遇到 GPU 用例失败，**本节的四条命令仍是定位「是 uvm 没加载还是代码真错」的第一步**。

> 教训：看到 ctest 大面积 **Skipped 不要当成"这机器没 GPU，正常"**。先查 `cuInit` 返回码。
> Skipped 会掩盖真实回归——KI-1（设备全局不跨 kernel 共享，"能编译、结果不对"）当年就是靠真机
> e2e 发现的。修好 uvm 后本机 `126/126` 全过、**零 SKIP**。

---

## 2. 「能编译、看着跑通、结果不对」—— 三个真 bug 的教训

M4 阶段本轮修掉三个缺陷，**全部属于 golden 文本断言抓不到、只有真机 e2e 能暴露**的类型：

| 缺陷 | 症状 | 根因 |
| --- | --- | --- |
| `cudaGetSymbolAddress` 改写永不命中 | 主机源里残留 `cudaGetSymbolAddress` → 未定义标识符 | 标识符长度写成 **21**，实际 **20** |
| device 源 `(void)0` 替换炸掉（**既有缺陷**） | `coolError_t e = cudaMemcpyToSymbol(...)` → `= (void)0` 编译失败 | 只考虑了语句位置，未考虑有返回值的表达式位置；已统一改 `coolSuccess` |
| `haccMemcpyFromSymbolAll` 参数顺序反了 | 首次实测 `err=1 (InvalidValue)` | 照 `ToSymbol` 的 `(symbol, src, ...)` 写成 `(desc, dst, ...)`，实为 `(dst, symbol, ...)` |

> 教训：这类缺陷**只有真机 e2e 能暴露**。新增符号/API 类改动，务必配一条真机用例，
> 不要只靠 golden 文本断言。

同类但属于**未修复**的缺陷（wmma 三条红线、递归深度上限等）见 [known-issues.md](known-issues.md)。

---

## 3. `ptxas` 必须可执行 —— 否则形态测试报 `Not Run`，不是失败

**症状**（2026-11-27 实测）：`make check` 报一条失败，其余 345 条全绿：

```text
244 - golden_device_il_to_ptx_atomic_incdec_ptxas (Not Run)
```

只有加上 `--output-on-failure` 才看得到真正原因：

```text
Could not find executable ptxas
Unable to find executable: ptxas
```

**根因**：`tests/CMakeLists.txt` 里 ptxas 形态测试的命令写的是裸 `ptxas`
（`COMMAND ptxas -arch=sm_80 -o ...`），完全依赖 `PATH`。本机 `ptxas` 装在
`/usr/local/cuda/bin/ptxas`（CUDA 13.4），该目录**不在 `PATH`** 里。
不是代码回归，是环境缺一项。

**为什么容易误判**（三条都实际踩过）：

1. 报错文本是 ctest 的 `Not Run`，夹在 346 条测试输出中间，读起来像「测试自己坏了」，
   而真正的信息「找不到可执行文件」被挡在 `--output-on-failure` 后面；
2. **`nvidia-smi` 正常、CUDA 运行期能跑 ≠ toolkit 的 `bin` 在 `PATH`** —— 驱动侧的
   `libcuda.so` 与 toolkit 的 `bin` 是两回事，§1 那套 uvm 检查查不出这个；
3. 只有依赖 ptxas 的少数用例受影响，其它全绿，容易被当成偶发、重跑一次「好像又好了」。

**处置**（**不是** `git commit --no-verify`）：

```sh
PATH=/usr/local/cuda/bin:$PATH make check
PATH=/usr/local/cuda/bin:$PATH git commit ...   # pre-commit 的 project check 也要它
```

判据：该测试转 `Passed`，`make check` 回到 **346/346**、零 SKIP。

**为什么不能改成「找不到 ptxas 就跳过」**：`llc` **不校验** intrinsic 名与类型
（hacc C12 的教训：`vote.*` / `activemask` 名字写错不报错，静默变成外部函数调用），
ptxas 是唯一一道汇编器级校验关。把它降级成 SKIP，等于悄悄去掉一档门禁。

**已治本（2026-11-27）**：`tests/CMakeLists.txt` 顶部统一
`find_program(HACC_PTXAS_EXECUTABLE ptxas HINTS /usr/local/cuda/bin $ENV{CUDA_HOME}/bin
$ENV{CUDA_PATH}/bin)`，所有 ptxas 形态测试走同一个 helper `hacc_add_ptxas_test()`：

- **找到**（本机实测：不把 CUDA 加进 `PATH` 也能命中 `/usr/local/cuda/bin/ptxas`）→ 用
  **绝对路径**汇编，不再依赖运行期的命令名解析；
- **找不到** → 配置期 `message(WARNING)` 打出补法，并注册一条**显式 SKIP**
  （`exit 77` + `SKIP_RETURN_CODE 77`）。**不再是 `Not Run`，也不是「悄悄不注册」** ——
  后者会让测试总数变少，而 `check-strict` 靠 `grep ***Skipped` 计数，抓不到「凭空消失」。

**两个门禁的语义差别（一并验证过）**：`make check` 允许 SKIP（打印 `⚠ 2 个测试被 SKIP`，
无 toolkit 的机器必须能跑）；`make check-strict` 判失败（`✗ 2 个测试被 SKIP`，退出码 2）。

**反向验证（AGENTS ②）**：注入 `-DHACC_PTXAS_EXECUTABLE=`（**空值**；`-NOTFOUND` **不行** ——
CMake 对 NOTFOUND 值会重新搜索，而 `make` 的 configure 步骤会把它自愈回「找到」，第一次注入
就是这么假绿的）→ 两条测试变 `***Skipped`、`check-strict` 退出码 2 → 回滚（`-U` 清缓存）→
`346/346` 零 SKIP、退出码 0。

**顺带修掉的同类隐患**：`golden_device_ptx_wmma_ptxas` 原本是「找不到 ptxas 就不注册」，
在没装 toolkit 的机器上会**静默消失**（总数少一条，`check-strict` 也抓不到）。现在与另一条
走同一 helper，缺工具时变显式 SKIP。
