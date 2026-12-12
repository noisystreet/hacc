# hacc

hacc 是 [coolrt](../coolruntime) 的**编译前端**，用于补上 coolrt 架构中明确列为 Non-Goal 的一环：
**CUDA C++ 编译前端**。它把 **CUDA C++ 子集**源码（`__global__` / `<<<>>>` / `dim3` / 内置变量等）
编译为：

1. **设备端**：`nvptx64` 目标的 **PTX**（可选经 `ptxas` 得到 **cubin**）；
2. **主机端**：普通 C++ 目标文件，含 `__global__` 的**主机桩**与**内核注册**，
   `<<<>>>` 启动被改写为对 coolrt `coolLaunchKernel` 的调用。

目标是在**编程模型语义**上对齐 cudart，让以 CUDA 写法编写的源码能以接近原样的方式编译并运行在 coolrt 上。

> 定位：hacc 是 coolrt 的编译前端，**不是** nvcc 的复刻。范围与边界见
> [ADR 0004](docs/adr/0004-cuda-cpp-subset-scope.md)。

## 命名

本生态在命名上与 NVIDIA/CUDA 生态逐层对位：

| 层 | NVIDIA 生态 | 本生态 |
| --- | --- | --- |
| 厂商 vendor | NVIDIA（`nv`） | **HAPPY**（`ha`） |
| 运行时 / API | CUDA（`cuda*`） | **COOL**（[coolrt](../coolruntime)，`cool*`） |
| 编译器 compiler | `nvcc` | **`hacc`** |
| 前端 front end | `cudafe++` | **`coolfe++`** |
| 设备编译器 device compiler | `cicc` | **`coolicc`** |

`hacc` = `ha`(ppy) + `cc`，即 HAPPY 的 C/C++ 编译器，角色等同 `nvcc`，但**不是**其复刻。

`coolfe++`（前端，基于 EDG C++）与 `coolicc`（设备编译器，LLVM/NVVM）分别对位 `cudafe++` 与 `cicc`；
对位细节见 [compiler-implementation-plan.md](docs/compiler-implementation-plan.md) §4.1。

## 状态

**子集 S1 已完成（M4.0–M4.6）**：设备后端（LLVM IR → PTX，M1.1）、前端
（`.cu` → EDG IL → LLVM IR → PTX，M1.2）、主机路径（M2：`<<<>>>` 改写、主机桩 + 内嵌 PTX
映像 + 惰性注册、driver 编排主机编译链接，**`.cu` 一步到可执行文件**）、子集 S0（M3：
`__shared__` / `__constant__` / 向量类型 / `dim3`）与子集 S1（M4：`__device__` 设备全局 /
`__restrict__` / `__threadfence*` / 原子内建 / 指针地址空间传播 / samples 与边界用例）均已打通。
真 kernel 已在本机 GPU 上跑通并校验结果。

**M5.1 已支持内核内循环**（`while` / `for` / `do-while`），**M5.2 补上 `break` / `continue`**
（EDG 把它们降为 `stmk_goto` + `stmk_label`），**M5.3 补上 `switch`**（比较链 + case 块，
fallthrough 由顺序执行天然成立），**M5.4 补上自定义 `__device__` 函数调用**（发射独立设备函数，
PTX 里是 `.func` + `call.uni`，前向/相互调用皆可）——此前内核体里连循环都写不了，
只能写「一线程一元素」的演示 kernel。**逻辑运算 `&&` / `||` 按 C 语义短路求值**（条件分支 +
PHI，左侧已决定结果时右值的副作用不执行），指针复合赋值 `p += i` / `p -= i` 一并支持。
剩余边界见 `docs/TODO.md` C11（非阻塞：内联优化、range-for/asm/coroutine）。递归设备函数**不做前端拦截**——实测可正常执行，真正的限制是默认 1 KiB 调用栈深度（约 30 层，见 [KI-4](docs/known-issues.md)）。

**MMA / Tensor Core 已打通并做过真机数值验证（C12 的 A1–A5 全部完成，ADR 0008 已批准）**：`cool_wmma_*` 五条内建
（load.a / load.b / load.c / mma / store.d，**出参 ABI**）→ `llvm.nvvm.wmma.m16n16k16.*`，
PTX 产出 5 条 `wmma.*` 指令、`ptxas` 汇编通过；单 warp 的 `D = A×B + C` 与 CPU 参考
逐元素一致（`worst abs diff = 0`），并把「A/B 传反」的反向验证跑过（必须变红才算数）。
三条红线（整 warp 一致执行 / 缓冲 32B 对齐 / D = A×B + C 的顺序）写在
`coolruntime/include/cool/device_builtins.h`，hacc 侧不设防 —— 它们的「静默出错」现状记为
[KI-3](docs/known-issues.md)；范围与取舍见 [ADR 0008](docs/adr/0008-tensor-core-subset.md)。

**S2 进阶子集：数学内建与 `__launch_bounds__` 已可用（T3 / T4）**：16 个 f32 数学内建
（`sqrtf` / `fabsf` / `fminf` / `fmaxf` / `floorf` / `ceilf` / `truncf` / `rsqrtf` /
`__fmaf_rn` / `__fsqrt_rn` / `__frcp_rn` / `__fdividef` / `__expf` / `__logf` / `__sinf` /
`__cosf`）各自映射到**单条 PTX 指令**。需要 libdevice 精确实现的 `sinf` / `cosf` / `expf` /
`logf` / `powf` **一律不收录**——调用时明确报错并建议改用近似内建，绝不静默降级成 `.approx`。
`__launch_bounds__(…)` 现在可编（coolrt 侧提供两端可见空宏），但**不映射**到 PTX
`.maxntid` / `.minnctapersm`（`-O0`、不做寄存器压力优化，映射无收益）。
**模板 `__device__` 函数支持了**：隐式推导与显式实参都行，同文件多个实例共存（实例按签名
唯一化为 `twice__float_float` 这类名字，kernel 名不变）。前提是前端带 `--instantiate=used`
（默认下 EDG 只把实例写成声明、没有函数体）；**模板 kernel（T2）仍未支持**。
详见 [docs/s2-plan.md](docs/s2-plan.md)。

**安装面与外部校验器**：`cmake --install` / `make install` 已支持（C36），装 `bin/{hacc,coolfe++,coolicc}` +
`include/coolcc/` + `lib64/cmake/hacc/haccConfig.cmake`，默认前缀 `/usr/local/cool`。
质量门里除 ptxas 兜底外，还接了 **ctxas** 的 PTX 语义校验（M1）—— 它只吃文本 PTX、
不链 LLVM/EDG，所以在**没装 CUDA toolkit** 的机器上仍能拦住未知指令名 / 架构门槛 /
未定义外部调用（那几条 ptxas 兜底此时只是 SKIP）。`make check` 应为 365/365。

主机编译默认调用 `g++`；可用 `--host-cxx <path>`（或 `$HACC_HOST_CXX`）切到 `clang++`
（已验证可编）。**前端**系统头探测仍固定取 GCC 的头：EDG 按 GCC 语义解析，clang 的
resource-dir 内建头会让它成片报错，详见 [docs/TODO.md](docs/TODO.md) 的 B8。

> 指针地址空间按 `cool_address_space(n)`（0/1/3/4/5）**显式标注**传播；未标注一律 generic，
> 不猜、不静默升格，非法取值编译期报错。见
> [m4-subset-s1-plan.md](docs/m4-subset-s1-plan.md) §3.6。

```sh
# 一步到可执行文件（默认 --emit=exe）
build/hacc tests/golden/e2e/vector_add.cu -o vector_add
./vector_add        # → vectorAdd OK: 256 elements verified

# 用户示例集（结果自校验；无 CUDA 设备时打印 SKIP 并返回 77）
build/hacc samples/atomic_reduce.cu -o atomic_reduce && ./atomic_reduce
# → atomicReduce OK: sum(0..127) = 8128
```

### 中间产物与 `-keep`

`--emit=exe` 成功时默认只留可执行文件；`-keep`（`--keep`）保留中间产物，`--keep-dir <d>`
指定目录（默认当前工作目录）。**失败时始终保留并在 stderr 列出清单**，便于定位断在哪一阶段：

| 文件（`<stem>` = 输入文件名去扩展名） | 内容 | 对应 nvcc |
| --- | --- | --- |
| `<stem>.hacc.il` | EDG IL（device 中间表示） | `.cudafe1.gpu` |
| `<stem>.hacc.cpp` | 前端输出的 host 源（**未拼桩**） | `.cudafe1.cpp` |
| `<stem>.hacc.stub.cpp` | 主机桩 + 注册 | `.cudafe1.stub.c` |
| `<stem>.hacc.gen.cpp` | 桩 + host（主机编译的实际输入） | — |
| `<stem>.ptx` | 设备映像 | `.ptx` |

`make check`：**340/340 全绿、零 SKIP**（2026-11-14 实测；golden / e2e / samples / 诊断用例；`make check-strict` 让任何 SKIP 直接失败）。子集外的构造一律
**fail loud**（编译失败并给出源位置），不静默产出错误代码——例如 `double` 等未覆盖的
原子类型、函数内的 `__device__` 声明；已确认的缺陷记录在
[known-issues.md](docs/known-issues.md)。

## 构建与使用

```sh
# 默认构建（不依赖 EDG/LLVM，骨架可编译、可测）
make check

# 启用 LLVM/NVPTX 设备后端（C1：系统 LLVM，锁 19.x）
cmake -S . -B build -DHACC_WITH_LLVM=ON -DLLVM_DIR=/usr/lib/llvm-19/lib/cmake/llvm
cmake --build build -j

# M1.1：LLVM IR → PTX（最小内核）
build/coolicc --emit=ptx -arch=sm_80 tests/golden/device/empty_kernel.ll

# 多 TU：多个 .cu 各自走设备流水线，最后链接成一个可执行文件（仅 --emit=exe）
build/hacc a.cu b.cu -o prog
```

> `HACC_WITH_LLVM=OFF` 时 `coolicc` 仍可构建，但 `--emit=ptx` 走占位实现并明确报错。

### 安装（供其它项目使用）

```sh
make install                      # 默认前缀 /usr/local/cool（与 coolruntime 一致）
make install PREFIX=/opt/cool     # 换前缀

# 装出来的布局：
#   <prefix>/bin/{hacc,coolfe++,coolicc}   编译器本体（驱动 + 前端 + 设备后端）
#   <prefix>/include/coolcc/               随编译器分发的运行时头（生成的 host 代码 include 它）
#   <prefix>/lib64/cmake/hacc/             find_package(hacc CONFIG) → hacc::hacc
```

外部 CMake 项目：

```cmake
find_package(hacc CONFIG REQUIRED)   # 配 -DCMAKE_PREFIX_PATH=<prefix>
get_target_property(HACC_EXE hacc::hacc IMPORTED_LOCATION)   # 当 nvcc 用
```

驱动按「自身 exe 位置」推导 include 与 coolrt 根，所以 **coolrt 装到同一前缀**时
`<prefix>/bin/hacc` 不需要任何环境变量即可编译 `.cu`。

两点边界（都会在构建日志里显形，不会静默）：

- **EDG 前端（`cpfe`）与 `ptxas` 是构建期依赖**，装出来的 hacc 仍要用到它们；
  换机器时用 `$HACC_CPFE` / `$HACC_EDG_BASE` 指向本机的 EDG。
- 前缀含 `lib64` 时下游要显式展开（Debian 类系统上 CMake 默认**不搜 `lib64`**），
  否则 `find_package` 会找不到而报「未安装」。装到同一前缀的 coblas 已按此处理。

## 质量门（仅本地，不设 CI）

本项目**不做 CI**，质量门统一由本地入口承担：GPU 前置（`nvidia_uvm`）不适合托管 runner，
EDG 前端（~853MB）也不该每次重拉。

```sh
make check          # fmt-check + ccn + build + test
make check-strict   # 同上，但 SKIP 即失败 —— 有 GPU 的本机 / 发布前用这个
pre-commit install  # 一次性：之后每次 commit 自动跑 make check 与 make ccn
```

**判定「算不算过」的规矩**（比看绿字更重要）：

| 现象 | 结论 |
| --- | --- |
| `make check` 绿 + **零 SKIP** | 真过 |
| `make check` 绿但有 `⚠ N 个测试被 SKIP` | **不算全过** —— 这些用例根本没跑 |
| `make check-strict` 绿 | 真过，且不用人眼去数 SKIP |

有 GPU 的机器上出现 SKIP 通常是驱动问题（先查 `nvidia_uvm`，见
[known-issues.md](docs/known-issues.md)）；无 GPU 的机器上 GPU 用例 SKIP 属正常。

## 设计要点（摘要）

- **前端**：基于 **2026-09-30 开源的 EDG C++ 前端**（`github.com/edgcpp/compiler`，Apache-2.0 WITH LLVM-exception）
  做词法/语法/语义，hacc 在其上识别 CUDA 扩展。见 [ADR 0001](docs/adr/0001-edg-cpp-frontend.md)。
- **设备端代码生成**：EDG AST/IL → **LLVM IR** → **NVPTX 后端** → PTX，**不依赖 nvcc**。
  见 [ADR 0002](docs/adr/0002-llvm-nvptx-device-backend.md)。
- **主机端对接**：生成主机桩 + 内嵌映像**惰性注册**，`<<<>>>` → `coolLaunchKernel`，
  **零 coolrt 改动**。见 [ADR 0003](docs/adr/0003-host-stub-fatbin-registration.md)。
- **语言范围**：CUDA C++ 子集，分 S0/S1/S2 三阶段。见 [ADR 0004](docs/adr/0004-cuda-cpp-subset-scope.md)。

## 主要文档

| 文档 | 内容 |
| --- | --- |
| [compiler-implementation-plan.md](docs/compiler-implementation-plan.md) | 编译器实现方案（主文档）：架构、流水线、目录、里程碑、风险 |
| [m1.2-il-to-llvm-plan.md](docs/m1.2-il-to-llvm-plan.md) | M1.2 方案：EDG IL → LLVM IR（选型、翻译核心、分步实施） |
| [m2-host-path-plan.md](docs/m2-host-path-plan.md) | M2 方案：主机路径（桩 + 内嵌映像 + `<<<>>>` 改写） |
| [m3-subset-s0-plan.md](docs/m3-subset-s0-plan.md) | M3 方案：子集 S0 完成（`__shared__` / `__constant__` / 向量类型 / `dim3`） |
| [m4-subset-s1-plan.md](docs/m4-subset-s1-plan.md) | M4 方案：子集 S1（原子 / `__threadfence*` / 设备全局 `__device__` / `__restrict__` / 地址空间传播） |
| [s2-plan.md](docs/s2-plan.md) | S2 方案：进阶子集（模板 device 函数 / 数学内建 / `__launch_bounds__` / 模板 kernel），含 T0 实测结论 |
| [edg-il-reference.md](docs/edg-il-reference.md) | EDG IL 表项速查（字段级参考，依据 `il_def.h`） |
| [known-issues.md](docs/known-issues.md) | **已知缺陷登记**（症状 / 复现 / 根因 / 绕过 / 修复方向），当前有 KI-3 / KI-4 / KI-5 |
| [ADR 0001](docs/adr/0001-edg-cpp-frontend.md) | 前端采用开源 EDG C++ 前端 |
| [ADR 0002](docs/adr/0002-llvm-nvptx-device-backend.md) | 设备端走 LLVM IR → NVPTX → PTX |
| [ADR 0003](docs/adr/0003-host-stub-fatbin-registration.md) | 主机桩 + 内嵌映像注册，`<<<>>>` → `coolLaunchKernel` |
| [ADR 0004](docs/adr/0004-cuda-cpp-subset-scope.md) | CUDA C++ 子集范围与分期 |
| [ADR 0005](docs/adr/0005-licensing-and-edg-distribution.md) | 许可证与 EDG 分发策略 |
| [ADR 0006](docs/adr/0006-il-to-llvm-translation-route.md) | IL → LLVM IR 的翻译路线：链接 EDG 库内存遍历 |
| [ADR 0007](docs/adr/0007-module-granularity-per-tu.md) | 模块粒度为编译单元（修订 ADR 0003，修复设备全局不跨 kernel 共享） |
| [ADR 0008](docs/adr/0008-tensor-core-subset.md) | Tensor Core（MMA / wmma）子集范围与三条红线（Accepted） |

## 计划的目录结构

```text
hacc/
├── include/coolcc/   # 随编译器分发的运行时头（主机桩/注册支持）
├── src/{driver,frontend,device,host,support}/
├── tests/{unit,golden,e2e}/
├── samples/
└── docs/{compiler-implementation-plan.md, adr/}
```

## 与 coolrt 的关系

```text
foo.cu ──hacc──▶ 设备映像(PTX/cubin) + 主机桩/注册 ──链接──▶ libcoolrt_static ──▶ 运行
                     \__________________ coolModuleLoadData / coolModuleGetFunction / coolLaunchKernel
```

hacc 依赖 coolrt 的现有公开 ABI，**不修改**运行时。

## 许可证与依赖获取

hacc 采用 **Apache-2.0 WITH LLVM-exception**（与 EDG、LLVM 依赖同源），见 [LICENSE](LICENSE)；
第三方归属见 [NOTICE](NOTICE)。

**EDG C++ 前端不随本仓库分发**：约 853MB 的 EDG 源码在配置期由 CMake `FetchContent`/`ExternalProject`
按**固定 commit** 按需拉取（`--filter=blob:none`），也可用 `-DHACC_EDG_ROOT=/path` 指向本地已构建副本。
策略与取舍见 [ADR 0005](docs/adr/0005-licensing-and-edg-distribution.md)。
