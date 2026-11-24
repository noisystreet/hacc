# 已知缺陷登记（Known Issues）

> 用途：记录**已确认但尚未修复**的缺陷。每条包含症状、复现、根因（定位到代码）、影响、
> 当前绕过、修复方向与验收方式。修复后把状态改为「已修」，注明修复提交，不要直接删除条目。
>
> 与 [TODO.md](TODO.md) 的分工：TODO 记「待拍板的决策 / 待排期的里程碑」，本文件记「已确认的
> 行为缺陷」。缺陷修复所需的排期决策仍写进 TODO。

---

## KI-1 设备全局变量不跨 kernel 共享（每个 kernel 各载入一份 module）

- **状态**：✅ **已修**（ADR 0007，模块粒度改为编译单元）
- **发现于**：M4.4 原子内建 e2e（提交 `699083f` 之前的一次中间版本）
- **影响面**：M4.1 起的所有设备全局变量（`__device__`），与原子/栅栏无关
- **严重度**：高（跨 kernel 的设备全局状态**静默失效**，不报错、不崩溃）
- **回归测试**：`tests/golden/e2e/dev_global_shared.cu`（`e2e_hacc_dev_global_shared_run`）

### 症状

kernel A 写入的 `__device__` 变量，kernel B 读不到。每个 kernel 看到的都是自己那份
「模块初始值」，而非上一个 kernel 留下的终值。

单 kernel 内一切正常，所以既有 golden / e2e 全部通过——包括 M4.1 的 `dev_global` 用例
（它只用一个 kernel）。

### 复现

```cuda
__device__ int g = 0;

__global__ void writer() { atomicAdd(&g, 1); }   // 128 线程 → g 应为 128
__global__ void reader(int* out) { out[0] = g; }  // 期望读出 128

int main() {
    writer<<<1, 128>>>(d_out);
    reader<<<1, 1>>>(d_out);
    coolDeviceSynchronize();
    // 实测：out[0] == 0，而非 128
}
```

同期还观察到：`reader` **自己**对同一批全局做的原子是有效的（`atomicExch` 的旧值/新值都正确），
只是看不到 `writer` 的写入——这正好把问题定性为「实例隔离」，而非原子实现有错。

### 根因

`src/host/stub_gen.cpp` 按**内核名**逐个生成模块状态：

```cpp
for (const std::string& name : kernel_names) {
    out += "static const unsigned char __cool_image_" + name + "[] = " + render_byte_array(ptx_text) + ";";
    out += "static coolModule_t __cool_module_" + name + " = nullptr;";
    out += "static std::once_flag __cool_once_" + name + ";";
    // KernelRegistration{ name, image, image_size, &kernel, &once, &module }
}
```

`include/coolcc/hacc_runtime.h` 的惰性注册再对**每个** registration 各做一次：

```cpp
std::call_once(*reg.once, [&reg] {
    coolModuleLoadData(&module, reg.image);            // ← 同一份 PTX 载入 N 次
    coolModuleGetFunction(&kernel, module, reg.name);
});
```

于是 N 个 kernel → N 次 `coolModuleLoadData` → 驱动创建 **N 个 module 实例**，每个实例
各自持有该 PTX 中全部 `.global` 变量的一份独立副本。

顺带两个佐证 / 副作用：

1. `__cool_image_<name>` 把**完整** `ptx_text` 重复渲染 N 份，二进制体积按 kernel 数线性膨胀。
2. M3.2 的 `haccMemcpyToSymbolAll` 必须遍历**所有** registration 去逐个模块填 `__constant__`
   符号——那本身就是在给这个设计打补丁。

### 影响

- 跨 kernel 的设备全局状态一律不可用：全局计数器、设备侧配置、分阶段归约的收尾读取、
  「kernel A 准备数据 / kernel B 使用」这类常见写法全部失效，且**无任何报错**。
- 用户若从小 kernel 数迁移到多 kernel 程序，会遇到「单测全绿、实际行为错」的静默故障。

### 当前绕过

需要跨 kernel 的状态放到**设备内存**（`coolMalloc` + 指针参数）里，而非 `__device__` 变量；
或把逻辑收进单个 kernel，用块内 `__syncthreads()` 同步。
M4.4 的 e2e（`tests/golden/e2e/atomics.cu`）即采用后者，并在文件头注明了原因。

### 修复方向（已实施）

> **已按 [ADR 0007](adr/0007-module-granularity-per-tu.md) 实施**：`ModuleRegistration`（每 TU 一个）
> 持有映像/模块/once，`KernelRegistration` 只留 `name` + `owner` + 槽位 + 取函数 once；
> PTX 只渲染一份。`haccMemcpyToSymbolAll` 的 fan-out 基数由「内核数」降为「TU 数」。

1. 把「模块」从 kernel 维度**上移到编译单元维度**：同一份 PTX 只载入一次，
   `KernelRegistration` 只保留 `name` + `kernel` 槽位，`module`/`once` 提到单元级。
2. 首启时一次 `coolModuleLoadData`，随后对每个 kernel 只做 `coolModuleGetFunction`。
3. 连带简化 `haccMemcpyToSymbolAll`：只有一份 module，无需遍历 fan-out
   （`__cool_all_regs` 的符号填充逻辑可退化为单模块操作）。
4. 注意生命周期：`coolModuleUnload` 现按注册项隐式管理，上移后需明确「进程级不卸载」或
   加显式的收尾钩子。
5. 兼容多 `.cu` 混合编译：若将来一次链接包含多个编译单元，需要按 TU 各自一个 module，
   而不是全局只有一个。

### 验收

1. 新增 e2e：`writer`（128 线程 `atomicAdd`）→ `reader`（拷出），断言 `out[0] == 128`。
2. 新增 e2e：两个 kernel 各自写**不同**的设备全局，交叉读取，断言互不覆盖、互不丢失。
3. 回归：既有 `make check` 全绿；顺带确认生成的主机桩中 PTX 只出现一次（体积不再随 kernel 数膨胀）。

---

## KI-2 `(void)expr` 生成非法 IR，编译直接失败

- **状态**：✅ **已修**（设备端 `translate_cast` 按「丢弃值」语义处理）
- **发现于**：写 KI-1 的回归测试时，用 `(void)out;` 抑制未使用参数
- **影响面**：设备侧所有 `(void)expr` 表达式语句；与主机路径无关
- **严重度**：中（编译期**失败**，非静默错误；但 `(void)x;` 是极常见的抑制警告写法，
  用户很容易撞上，且报错信息是 LLVM 的 verifier 文案，看不出是哪种写法不被支持）

### 症状

```cuda
__global__ void k(int* out) {
    int v = 1;
    (void)v;        // 或 (void)out;
    out[0] = v;
}
```

编译失败：

```text
coolicc: <hacc-ir>:12:19: error: void type only allowed for function results
  trunc i32 %2 to void          // 操作数为指针时是 `sext ptr %2 to void`
```

### 根因

`src/device/il_to_llvm.cpp` 的 `translate_cast` 把 `(void)e` 当成**真实类型转换**处理：
取 `map_type(expr->type)` 得到 `void` 类型，再走标量转换分支 `CreateIntCast(v, dst)`，
于是生成「转成 void 的转换指令」——而 LLVM IR 中不存在这种指令。

C++ 语义上 `(void)e` 根本不是转换，而是**丢弃值**：求值 `e`、保留其副作用、丢弃结果。

### 修复

`translate_cast` 在算出目标类型后先判 `dst->isVoidTy()`：命中则不生成任何指令，
直接返回操作数的值。操作数已由前面的 `translate_expr` 求值，故副作用（函数调用、
原子操作）完整保留；而 void 表达式的值不可能被使用（不能赋值、不能作实参），
唯一去处是被丢弃的表达式语句（`translate_statement` 的 `stmk_expr`）。

### 验收

`tests/golden/e2e/void_cast.cu`（`e2e_hacc_void_cast_run`），三条断言：

1. 指针 → void（原 `sext ptr` 形态）可编译；
2. 整型 → void 后值不被破坏（`out[0] == 7`）；
3. **`(void)atomicAdd(&g_n, 3)` 的副作用必须保留**（`g_n == 3`）——这条专门防「整条语句
   被忽略」式的错误修复。

实测：撤掉修复重新构建 → 用例在构建阶段失败于 `sext ptr %2 to void`；
恢复修复 → `voidCast OK: v=7 g_n=3`。

### 备注（未覆盖）

`(void)` 只覆盖「显式转 void 的表达式语句」。同类但未处理的情况：`(void)0;` 这类
纯字面量（应由同一路径覆盖，未单独测试）、以及放弃返回值直接用语句调用（`f();`，
本就合法，未受影响）。

---

## KI-3 MMA（wmma）三条红线：② 对齐已设防，① ③ 仍未设防

- **状态**：⚠️ **部分已修（2026-11-14）** —— **红线 ②（未对齐缓冲）已有编译期诊断**；
  ①（warp-uniform）与 ③（A/B/C/D 传反）仍未设防。
- **发现于**：C12 / [ADR 0008](adr/0008-tensor-core-subset.md) 实施（2026-10）
- **影响面**：所有使用 `cool_wmma_*` 内建的代码
- **严重度**：中（**静默出错**：能编译、能跑、数值不对 —— 与 KI-1 同一类）
- **规范位置**：`coolruntime/include/cool/device_builtins.h` 的 wmma 段注释
- **回归测试**：`tests/golden/e2e/diag_wmma_misaligned.cu`（必须编译失败 + 报源位置）
  ＋ `tests/golden/e2e/wmma_align_ok.cu`（**不许误报**的三种合法写法）

### 症状

下面三种写法**都能编译通过**、也能正常启动内核，只有结果错（或未定义行为）：

1. **把 mma 放进分支**：`if (threadIdx.x < 16) { cool_wmma_mma(&fd, &fa, &fb, &fc); }`
   —— mma 是 warp 级语义，32 个 lane 必须一致执行到调用点。
2. ~~**传未对齐缓冲**：`cool_wmma_load_a_row(&fa, a + 1);`~~
   —— ✅ **已修（2026-11-14）**：编译期报错，见下方「红线 ② 的修法」。
3. **A/B/C/D 传反**：`cool_wmma_mma(&fd, &fb, &fa, &fc);`
   —— C 层能抓（四个不同的结构体名），但**用强制转换绕过**后即静默出错；
   hacc 内部也一律按 32 字节处理，不做 fragment 类型校验。

### 红线 ② 的修法（已落地，口径值得沿用）

**为什么当初没修**：原文写「hacc 不读 `aligned`，要先补属性传递」。这条判断只对了一半 ——
**变量上的** `aligned(N)` 其实一直可读（C31 就用了 `a_variable::alignment`），真正缺的是
「对指针**表达式**做对齐推断」这一步。

**现在做的是「可证明才报错」**：

- 能静态确定的：显式 `aligned(N)`、对象自身类型的自然对齐、**常量**元素偏移
  （`sa + 1` 这类正是本条记的例子）、`gcd(基址对齐, 偏移字节数)` 的组合；
- 证不出来的：**一律放行**。内核参数指针是典型 —— 它指向的全局内存在 CUDA 下由调用方
  保证 256 字节对齐，编译器无权假设它错（把参数按「指针大小 8 字节」算会误杀
  `wmma.cu` 这类正常写法，反向验证 B 实测过这一点）。
- 元素大小/自然对齐**手算**而不是问 DataLayout：本模块没有设 DataLayout
  （全仓无 `setDataLayout`），空布局下 `getABITypeAlign` 不可信。

### 为什么 ① ③ 仍没修

- 第 1 条要判「调用点是否位于 warp-uniform 控制流」，需要控制流分析。一期的 fail-loud
  策略是「不支持就报错」，而这条是「支持了但用错」，语义不同，不能靠同一条路径挡。
- 第 2 条 ~~要读类型的 `aligned` 属性并对指针实参做对齐推断~~ → ✅ 已完成（见上）。
- 第 3 条已用「四个互不相同的结构体名」把可控部分挡在 C 编译器这一层，剩余的转换绕过
  属用户主动行为。另：hacc 内部按 32 字节处理，本可以顺手校验 fragment 实参类型，
  但强制转换能绕过，收益有限。

### 当前绕过

按 `device_builtins.h` 注释执行：整 warp 一致执行、缓冲走 `coolMalloc`（实测 256B 对齐）、
顺序固定 `D = A×B + C`。红线 ② 已不必靠「对齐是巧合」——写错会直接编不过。

### 修复方向（剩余）

① warp-uniform 诊断（需控制流分析，成本最高）→ ③ 保持现状（C 层已挡一部分）。
② 已完成，且它的**对齐推断**（`pointer_alignment`）是通用工具，将来若要给
`ld.shared`/向量加载加对齐诊断可以直接复用。

### 验收方式

- 红线 ③：`tests/golden/e2e/wmma_e2e.cu` 抓**数值后果**（A/B 传反 → 192/256 元素不匹配、
  worst diff 30 → 变红）。
- 红线 ②：`diag_wmma_misaligned.cu`（必须编译失败，且 `check_diag_position.sh` 校验
  行号、`check_diag_fail.sh` 校验文案）＋ `wmma_align_ok.cu`（三种合法写法必须放行）。
- 红线 ①：仍**没有**回归覆盖；若将来修，应加一个「必须编译报错」的诊断用例。

---

## KI-4 递归设备函数可用，但深度受 1 KiB 调用栈限制（超出后是**静默错值**）

- **状态**：✅ **已有正面解法**（2026-11-14：coolrt 封装了 `coolDeviceSetLimit`）。
  默认 1 KiB 栈仍然只够约 30 层 —— 这部分是平台限制；但调用方现在有官方手段调大，
  不必再自己声明 `cuCtxSetLimit`。
- **发现于**：C11 余项排查（2026-10）。原 TODO 写着「递归的设备函数会生成 PTX 但 `ptxas`
  会拒绝（CUDA 不支持递归）」——**实测不成立**，见下。
- **影响面**：所有 `__device__` 递归（含互递归）
- **严重度**：中（若不检查 `coolDeviceSynchronize` 返回值，就是静默错值）
- **回归测试**：`tests/golden/e2e/recursion.cu`（`e2e_hacc_recursion_run`，含「栈调大后
  n=50 必须算对」）+ 形态断言 `golden_device_il_to_ptx_recursion_call`（PTX 里必须有
  `call.uni`，见下方「改用例时踩到的坑」）

### 症状

递归深度较浅时结果正确；深度一大，`coolDeviceSynchronize` 报错、**结果槽位保持初值**
——不崩溃，但也不算成功。

**返回码**：早先记录为 `999`（`coolErrorUnknown`）；P6 R2 补齐错误码后，2026-11-14
本机实测是 **`700`（`coolErrorIllegalAddress`）**——栈越界被驱动归到非法访存，
语义更贴切。看到任一个都应先怀疑「调用栈不够」。

本机（RTX 4060 Laptop / sm_89 / 驱动 595.58.03）实测的深度界限（**当前递归体**；
探针 `build/spike_rec/depth_probe`，每档跑在**独立进程**里，见下方 sticky 说明）：

| 深度 n | 默认 1 KiB 栈 | 64 KiB 栈 |
| --- | --- | --- |
| 5 / 10 / 30 | ✅ 通过 | ✅ 通过 |
| 50 / 100 / 200 | ❌ 溢出（`700`） | ✅ 通过 |
| 500 / 1000 / 2000 | ❌ 溢出（`700`） | ✅ 通过 |
| 5000 / 100000 | ❌ 溢出（`700`） | ❌ 溢出（`700`） |

据此反推**每层帧约 20–32 字节**（1 KiB 过 30 层、过不了 50；64 KiB 过 2000、过不了 5000）。

**溢出是 sticky error（2026-11-14 实测）**：一次 `700` 之后，**同一进程内后续所有
launch 都会继续失败** —— 溢出后复跑 n=5（原本通过）同样返回 `700`。两个直接后果：

- **调大栈必须在第一次溢出之前**，别指望「先跑挂一次、再加栈重试」；
- `recursion.cu` 把「深递归 n=100000」放在**最后一步是刻意的**，不要调整顺序，
  否则它前面的断言会被已污染的上下文带红。

（`depth_probe` 第一版就栽在这上面：它在同一个进程里先扫默认栈、再设 64 KiB 重扫，
结果第二阶段「连 n=5 都失败、且 limit 回读仍是 1024」——那不是 limit 没生效，
而是上下文早被第一阶段的溢出让废了。**多阶段测量必须分进程。**）

**改用例时踩到的坑（务必记住）**：C27 给端到端接入 `-O2` 之后，原来那句
`return n + rec_sum(n - 1)` 被 LLVM **闭式化成 `n(n+1)/2`**，PTX 里连 `call.uni`
都没有。于是 `recursion.cu` **数值全绿，却完全没测到递归**——把栈设回 1 KiB
它照样通过（2026-11-14 实测确认，反向验证时才暴露）。现在递归体每层读一次全局内存
（结果依赖运行时数据，无法归纳），并由形态断言 `golden_device_il_to_ptx_recursion_call`
锁住 `call.uni`。这是 AGENTS ① 的又一实例：**只有数值断言等于没测语义**。

### 根因

两条叠在一起：

1. hacc **不做内联**，`__device__` 函数在 PTX 里是真 `.func` + `call.uni`。这是刻意的
   （`-O0` 语义，见 C11 的「内联优化」待办），也正因为如此**递归才能跑通**——nvcc 在非 RDC
   模式下会试图内联，递归内联不了才报错。
2. PTX 设备函数调用用的是**硬件的 per-thread 调用栈**，CUDA 默认只给 1 KiB。按每层
   若干十字节估算，正好落在 30–50 层之间。

### 当前绕过

**首选**（P6 R1 附带，2026-11-14 起，别再自己写 driver API）：

```c
#include <cool/cool_runtime.h>

coolDeviceSetLimit(coolLimitStackSize, 64 * 1024);   // 底层 cuCtxSetLimit(CU_LIMIT_STACK_SIZE)
```

它会按需初始化上下文，直接调即可；`coolDeviceGetLimit` 可读回确认生效。
**实测（64 KiB）**：n=2000 仍算对、n=5000 起溢出 —— 大致「每 KiB 栈 30 层」。
极端深度 n=100000 仍溢出（属预期，见「验收方式」）。
传 **0** 会被 coolrt 拒绝（`coolErrorInvalidValue`）—— 驱动本身接受 0，但 0 栈意味着
之后任何设备函数调用都必然失败。

历史写法（仅作对照）：手写 `extern "C" int cuCtxSetLimit(int, unsigned long)`，
`CU_LIMIT_STACK_SIZE = 0x00`（**不是 0x08**，写错返回 800 NOT_SUPPORTED）。

### 修复方向（若要排期）

1. ~~**coolrt 封装 `coolDeviceSetLimit`**（对齐 `cudaDeviceSetLimit`）~~ —— ✅ **已完成**
   （2026-11-14）：`coolDeviceSetLimit` / `coolDeviceGetLimit` + `coolLimit` 枚举，
   单测 `test_limit`，回归锚点就是本条的 `recursion.cu`。
2. **不做「前端拦截递归」**：递归在 sm_89 上合法可用，拦掉等于禁掉有效用法；
   而且静态也无法判定运行期深度，拦不准。

### 验收方式

`recursion.cu` 断言的是下面三条，而不是「递归能不能用」：

- 浅递归（n=10）**必须算对** —— 防止有人以「递归不支持」为由加拦截；
- **把栈调到 64 KiB 后，n=50 必须算对** —— 这是 KI-4 的正解回归锚点；
- 深递归（n=100000）**要么算对、要么报错**，**绝不接受「sync_er=0 但值是错的」**。

> **这一步必须留在最后**：溢出是 sticky error（见「症状」），它会污染上下文，
> 后面任何 launch 都会跟着失败。

反向验证（两条都做过，2026-11-14）：

1. 把 `coolDeviceSetLimit` 的 64 KiB 改回 1 KiB → `e2e_hacc_recursion_run` 变红：
   `recursion FAILED[stack-64K]: n=50 sync_er=700 got=-1 want=219`（报错点正是预期那一步）；
2. 把递归体改回可归纳的形状（`+ 1`）→ `golden_device_il_to_ptx_recursion_call` 变红
   —— 证明形态断言能独立抓住「递归被优化掉」，不依赖数值断言。

（历史记录：更早还把 kernel 实参改成 `n-1` 做过一次数值注入，报
`FAILED[shallow]: n=10 sync_er=0 got=45 want=55`。）

---

## KI-5 「有声明、无定义」的 `__device__` 函数被静默编译成**返回 0 的空函数**

- **状态**：✅ **已修复**（2026-10-25；由 S2 T3 的 T0 探针发现，当轮修复）
- **发现于**：S2 数学内建的 T0 摸底（`docs/s2-plan.md` §2.3）
- **影响面**：任何**只声明、未定义**的 `__device__` 函数。典型场景：用户自己写
  `__device__ float sqrtf(float);` 想调设备端数学库；以及**将来 coolrt 补数学内建声明**时
- **严重度**：**高**（编译、链接、运行全部成功，结果恒为 0 —— 纯静默错值）
- **回归测试**：`tests/golden/negative/undefined_device_fn.cu`（负向：调用必须报错）、
  `tests/golden/negative/declared_unused_device_fn.cu`（正向：只声明不调用不报错、
  PTX 里也不留空函数体）、`tests/golden/e2e/device_forward_ref.cu`（前向引用数值）

### 症状

```cuda
__device__ float sqrtf(float);                  // 只有声明，没有任何实现
__global__ void k(float* out, float x) { out[threadIdx.x] = sqrtf(x); }
```

`hacc` 编译链接全过、`ptxas` 通过、运行不报错，但 `sqrtf(4.0)` **返回 0**（应为 2）。

PTX 里看到的不是外部引用，而是一个**定义**：

```ptx
.visible .func  (.param .b32 func_retval0) sqrtf(
	.param .b32 sqrtf_param_0
)
{
	mov.f32 	%f1, 0f00000000;      ← 直接返回 0.0
	st.param.f32 	[func_retval0+0], %f1;
	ret;
}
```

注意是 `.visible .func` 而非 `.extern .func`：它不会在链接期暴露问题。

### 根因

[`emit_all_routines`](../src/device/il_to_llvm.cpp) 对**所有**带 `cool_device` 属性的 routine
无条件调用 `define_routine_body`，不区分「有定义」和「仅声明」：

1. `define_routine_body` 里仅当 `r->function_def_number != 0` 才去找函数体 scope；
2. 只有声明时 `body_scope == nullptr`，跳过语句翻译；
3. 随后走到末尾兜底（`il_to_llvm.cpp` 约 2503–2511 行）：非 void 函数补
   `CreateRet(Constant::getNullValue(ty))` —— 本意是「C 里非 void 函数无 return 是 UB，
   给确定性行为」，但它**无法区分**「函数体翻译完但没写 return」与「根本没有函数体」。

于是「无定义」被伪装成「有定义但没 return」，生成一个合法的空函数体。

### 为什么危险（比编不过严重得多）

`__launch_bounds__` 那类问题（S2 T4）是**编不过**，用户立刻发现。本条是**编得过、跑得动、
结果不对**，与 KI-1 / KI-4 同类，只有真机数值断言能抓。

**直接后果**：S2 T3（数学内建）**绝不能只在 coolrt 补声明**。那样会把当前的
`identifier "sqrtf" is undefined`（fail loud）降级成「静默返回 0」，是严重退化。

### 已采用的修复（2026-10-25）

改动都在 [`il_to_llvm.cpp`](../src/device/il_to_llvm.cpp)：

1. **不再为「仅声明」的设备函数发射函数体**（`emit_all_routines`）：去掉之后，末尾那个
   「非 void 函数补返回零值」的兜底不会再把它变成一个合法的空函数。
2. **全部 body 发射完毕后统一报错**（`require_called_device_functions_defined`）：对仍是
   LLVM declaration、且**被引用过**（`!use_empty()`）的设备函数 `fail`，信息形如
   `调用了只有声明、没有定义的设备函数 sqrtf`。

   **判据为什么用「被调用」而不是「无定义」**：coolrt 将来会成批声明数学内建
   （`sqrtf`/`sinf`/…），用户只用到其中几个。若「无定义即报错」，任何 `#include` 都会炸
   ——那是把修复做成新缺陷。`declared_unused_device_fn.cu` 锁定这个方向。
3. **检查必须放在最后**：前向引用（声明 → 调用 → 定义）时，调用点的翻译早于定义体填充，
   就地检查会误报——`device_call.cu` 的真实结构立刻把这个错误暴露了出来（第一版实现就
   栽在这里）。

### 顺带修掉的隐患：同名声明/定义会产生重复 PTX 符号

「声明」与「定义」在 IL 里是**两条独立 routine 记录**，而 `declare_routine` 每次都
`Function::Create` 一个新对象。原始实现下 `device_call.cu` 的 PTX 里会出现**两个同名
`forward_use`**：一个是声明（`.func ... forward_use(...) ;`），一个有 body。

**实测结论（避免夸大）**：ptxas 恰好把调用解析到有 body 的那份，所以**前向引用的数值
本来就是正确的**——这不是一条错值缺陷，只是重复符号隐患。现在纯声明会复用同名定义的
LLVM 函数（`declare_device_functions` 先建有定义的），重复符号消失。

### 验证

- 负向：`undefined_device_fn.cu` → 编译失败，报
  `调用了只有声明、没有定义的设备函数 sqrtf`
- 正向：`declared_unused_device_fn.cu` → 编译通过，且 PTX 里没有 `sqrtf` / `cosf` 的 `.func`
- 前向引用：`device_forward_ref.cu` → 真机数值 `out[i] == i*2 + 1`
- 全量 `make check`：**222/222** 通过
- **反向验证（如实记录）**：
  - 去掉 `require_called_device_functions_defined` → 负向用例变红（编译又"成功"了）✅
  - 禁用「纯声明复用同名定义」→ 前向引用用例**仍通过**（ptxas 本来就能把声明与定义配对）。
    说明该用例锁的是「别退化成调到空函数」，而不是「修复前是坏的」——不要把它当作
    重复符号缺陷的回归证据。
