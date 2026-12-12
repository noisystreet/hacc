# S2 计划：进阶子集（模板 / 数学内建 / `__launch_bounds__`）

> 状态：**进行中**（2026-10 立项；**T1、T3、T4 已完成**；T2 未开工）。
> 上游：[ADR 0004](adr/0004-cuda-cpp-subset-scope.md) §S2 进阶（可选）。
> 相关：[已知缺陷 KI-4](known-issues.md)（递归深度限制）、[ADR 0007](adr/0007-module-granularity-per-tu.md)（设备符号不跨 TU）。
> 实测环境：RTX 4060 Laptop / sm_89 / 驱动 595.58.03 / `make check` 231/231
> —— **231 是 2026-10 立项时的注册数，不是现值**；当前值以 [TODO.md](TODO.md) 顶部为准。

## 1. 目标与范围

ADR 0004 的 S2 列了三块，本计划的判断是**它们的成本与收益差异极大，不应作为整体排期**：

| 子项 | 决策 | 一句话理由 |
| --- | --- | --- |
| 模板 `__device__` 函数 | ✅ **已完成**（T1） | 靠 `--instantiate=used` + 原型识别 + 签名唯一化 |
| 数学内建 | ✅ 做（T3） | 真实代码高频使用，现状是直接编不过 |
| `__launch_bounds__` | ✅ **已完成（T4）** | 实测原先**直接编不过**（非静默忽略）；已在 coolrt 头补空宏 |
| 模板 kernel | ⚠️ 缓（T2，可砍） | 需改写器 + 桩注册 + mangling 三处联动，成本数倍 |
| cubin / `cudaFuncGetAttributes` 元数据 | ❓ 摸底（T0） | `--emit=cubin`、`coolFuncGetAttributes` 均已在用，可能已完成 |

**总原则**：S2 是「可选进阶」，不得让 S0/S1 已稳定的路径退化。任何一项若必须改动
`<<<>>>` 改写器或桩注册的既有契约，先停下来评估，不硬上。

## 2. 实测现状（2026-10，本机）

以下都不是推测，是用临时探针跑出来的。探针用完已删，结论留档于此。

### 2.1 模板 `__device__` 函数：EDG 已经把活干完了

源码 `template <typename T> __device__ T twice(T v)`，在 kernel 里用 `twice(out[i])`
（推导 `<float>`）与 `twice<int>(3)`（显式）各实例化一次。IL 里的 routine 列表：

```
routine=twice ty_kind=8 ret_kind=15 p0_kind=15 device=1   ← 模板原型（T,T）= 罪魁
routine=k     ty_kind=8 ret_kind=1  p0_kind=7  global=1   ← 非模板 kernel
routine=twice ty_kind=8 ret_kind=4  p0_kind=4  device=1   ← twice<float>，已实例化
routine=twice ty_kind=8 ret_kind=2  p0_kind=2  device=1   ← twice<int>，已实例化
```

`kind` 对照 `agent_space/edg/src/il_def.h` 的 `a_type_kind`：
`1=tk_void`、`2=tk_integer`、`4=tk_float`、`7=tk_pointer`、`8=tk_routine`、**`15=tk_template_param`**。

**四条关键结论**（2026-10 实测复核；第 1 条推翻了立项时的判断）：

1. **实例不是「普通函数」——它没有函数体**。`twice<float>` 的签名确实是 `float(float)`，
   但 `function_def_number == 0`、`memory_region == 0`，即 IL 里只有声明。不加
   `--instantiate=used` 时 `il_to_llvm` 根本翻不出它，会在调用点按 KI-5 报
   「调用了只有声明、没有定义的设备函数」。加该选项后原型与实例都变成
   `defno=1 region=1 defined=1`，正常路径即可发射。
2. **模板原型靠两个 bit 识别**：`is_template_function` 对原型和实例**都为 TRUE**
   （单用会误伤实例），再叠加 `is_prototype_instantiation`（只有原型为 TRUE）。
   见 §6 的实测表。
3. **原型的 `map_type` 撞车仍在**——`twice` 的签名含 `tk_template_param`（=15），
   必须在声明阶段跳过。
4. **同名冲突**：三个 routine 都叫 `twice`，`device_functions` 用 `a_routine_ptr` 做 key
   所以内部查询没事，但 LLVM 名字必须唯一。现已按 LLVM 签名生成稳定后缀
   （`twice__float_float` / `twice__i32_i32`），不再依赖 LLVM 自动改名。

### 2.2 模板 kernel：坑更隐蔽

`template <typename T> __global__ void kt(T* out, int n)`（未 launch）的 IL：

```
routine=bump ty_kind=8 ret_kind=15 p0_kind=15 device=1   ← 模板原型（签名里有 T）
routine=kt   ty_kind=8 ret_kind=1  p0_kind=7  global=1   ← 原型，但签名「看起来正常」
routine=main ty_kind=8 ret_kind=2  p0_kind=-1
```

`kt` 的原型签名是 `void(float*, int)` —— **指针把 `T` 藏住了**，签名里查不到
`tk_template_param`，不会在 `map_type` 撞车，但函数体里的 `T` 运算无法翻译。

> **设计推论**：**不能用「签名里有没有 `tk_template_param`」来识别模板原型**，
> 会漏判 `kt` 这一类。必须找到 EDG 侧可靠的「这是模板」标志。见 §6。

另一条：`kt<float><<<1, 4>>>(d, 4)` 在**前端改写**阶段就失败——
`coolfe++: 源码改写失败：<<< 前未找到内核名（疑似歧义或非法启动语法）`，
改写器在 `kt<float>` 的 `<` 处就断了。

且**未被 launch 的模板 kernel 不产生实例**（EDG 以使用驱动实例化），所以模板 kernel
必然依赖改写器先认出 launch 语法——这两件事是绑死的。

### 2.3 其它两块

#### `__launch_bounds__`（T4）：此前不是「静默忽略」，而是**直接编不过**

```text
$ ./build/hacc --emit=ptx lb_two.cu          # __global__ void __launch_bounds__(256, 4) addk(...)
"lb_two.cu", line 2: error: incomplete type "void" is not allowed
  __global__ void __launch_bounds__(256, 4) addk(int* out) { ... }
"lb_two.cu", line 2: error: expected a ";"
```

根因：CUDA 限定符靠 `coolrt/include/cool/device_builtins.h` 的宏转成 EDG 属性
（`__global__` → `__attribute__((cool_global))`），而 `__launch_bounds__` **没有任何定义**，
于是 `void __launch_bounds__(256, 4) addk(...)` 被当成「`void` 类型的变量声明」解析。

处理（T4 已落地）：补两端可见的空宏 `#define __launch_bounds__(...)`。验收与反向验证见 §3 T4。

#### 数学内建（T3）：T0 探针已完成，**发现一个更严重的既有缺陷**（KI-5）

探针做法：对 15 个函数（`sqrtf` `fabsf` `fminf` `fmaxf` `floorf` `ceilf` `sinf` `cosf`
`expf` `logf` `powf` `rsqrtf` `fdividef` `__sinf` `__expf`）**逐个单独**编译，避免一个失败掩盖其余。

**第一层结论（现状）**：全部 15 个都**编不过**，但原因不是「PTX 里留未定义符号」，而是更早：

```text
"p_sqrtf.cu", line 2: error: identifier "sqrtf" is undefined
  __global__ void k_sqrtf(float* out, float x) { out[threadIdx.x] = sqrtf(x); }
```

即 **coolrt 的公开头里根本没有声明任何数学函数**。这层是 fail loud，尚属安全。

**第二层结论（关键，反直觉）**：假如有人把声明补上（`__device__ float sqrtf(float);`），
hacc 会让它**编译链接运行全部成功，但结果恒为 0**：

```text
编译+链接: OK
sqrtf(4.0) 实际返回 = 0   （正确值应为 2）
```

PTX 里生成的不是 `.extern .func` 外部引用，而是一个 `.visible .func` **定义**，函数体是
`mov.f32 %f1, 0f00000000; ret;`。已登记为 **[KI-5](known-issues.md)**（含根因与修复方向）。

**对 T3 排期的直接影响**：

1. **绝不能只做 coolrt 声明**。当前 `identifier undefined` 是 fail loud；补声明却不加 hacc 映射，
   会把「编不过」降级成「静默返回 0」——严重退化。
2. **KI-5 已修复**（2026-10-25）：现在「只声明、却被调用」会在编译期 fail loud，不再静默
   返回 0。T3 因此可以安全推进 —— coolrt 补声明 + hacc 侧「内建名 → intrinsic」映射表。
   注意映射必须生效于调用之前，否则会命中 fail loud（属于预期的中间状态，不是故障）。
3. 对照组已验证：带 body 的 `__device__` 函数正常生成真 `.func` + `call.uni`，所以问题精确定位在
   「有无定义」的判定，不是设备函数整体不可用。

## 3. 任务分解

每项都要求「正向用例 + 反向验证」——反向验证指故意把实现改错/期望值改错，确认用例变红。
本项目已有教训：**没验证过会变红的断言，等于没测**（见 KI-4 与 wmma 的 192/256 反向验证）。

### T0 摸底（0.5d，只读）

三个探针，避免把「已经能用」的东西当新功能重做：

1. `--emit=cubin` 到底到哪一步？ptxas 汇编是否已内置（`-keep` 会留 `.ptx`，说明已在调 ptxas）。
2. `__launch_bounds__(256, 4)` 现在什么反应：编过？报错？静默忽略？
3. `sinf` / `sqrtf` / `__fmaf` / `fabsf` 现在什么反应：编不过？编过但 PTX 里是未定义符号？

**验收**：三项各有明确结论，写回本文件 §2.3，不留下「大概吧」。

### T1 模板 `__device__` 函数 ✅ **已完成**（2026-10；`make check` 231/231）

实际落地与立项时的任务分解对照：

1. **可靠标志**：`is_template_function && is_prototype_instantiation`（spike 结论见 §6）。
2. **跳过原型 + 明确诊断**：`emit_all_routines` 的三处遍历都跳过原型；
   `warn_uninstantiated_templates` 对「一套实例都没有」的模板提示
   `模板 X 在本 TU 内未被实例化（无具体类型的调用），已跳过`。
3. **同名唯一化**：device 函数按 LLVM 签名生成稳定名（`twice__float_float` / `twice__i32_i32`），
   不再依赖 LLVM 自动改名；**kernel 名不动**（`cuModuleGetFunction` 的外部契约）。
4. **前提修正**：真正的开关是 **`coolfe++` 的 `--instantiate=used`**——不加它，EDG 只把
   实例写成声明，就算过了 `map_type` 也没函数体可用。（`tk_template_param` 的 `map_type`
   错误消息未改：原型现在在到达 `map_type` 之前就被跳过了。）

**已覆盖**：`tests/golden/e2e/template_device.cu`（`twice<float>` 推导 + `twice<int>` 显式，真机 64 元素）、
`device_template_instance_naming`（锁死实例命名）、`device_template_kernel_prototype_*`
（模板 kernel 原型不再产空 `.entry`，改为提示 + 拒绝发射）。

**反向验证**：去掉 `--instantiate=used` → `e2e_hacc_template_device_build` 与
`device_template_instance_naming` 均变红（实测报告「调用了只有声明、没有定义的设备函数 twice」）；
把期望值改成 `5.0f * i` → 数值 63/64 不匹配。

### T2 模板 kernel（2–4d，建议缓）

三处联动，缺一不可：

1. 改写器认出 `kt<float><<<...>>>`（含嵌套 `>>` 与 `<<<` 的歧义，
   [m2-host-path-plan.md](m2-host-path-plan.md) §3.2 已记录该风险：歧义则 fail loud）。
2. 桩生成按**实例**注册，PTX 符号名与 `cuModuleGetFunction` 用的名字对齐。
3. 主机侧能区分 `kt<float>` 与 `kt<int>` 是两个独立注册项。

**建议一期不做**：手写模板 kernel 的场景远少于模板 device 函数，成本却是数倍，
且会牵动已稳定的改写器与桩生成。

**若要做，先 spike**：用一个临时 hack 让 `kt<float><<<>>>` 穿过改写器，确认 EDG 实例出的
`kt<float>` routine 的**名字与签名**，再谈改动。

### T3 数学内建（1–2d，现实收益最高）✅ **已完成**

**落地内容**：16 个 f32 内建，全部映射到**单条 PTX 指令**（`--emit=ptx` 逐个核对过）。

| C 名 | PTX 指令 | 精度档 |
| --- | --- | --- |
| `sqrtf` | `sqrt.rn.f32` | 精确 |
| `fabsf` | `abs.f32` | 精确 |
| `fminf` / `fmaxf` | `min.f32` / `max.f32` | 精确 |
| `floorf` / `ceilf` / `truncf` | `cvt.rmi` / `cvt.rpi` / `cvt.rzi` | 精确 |
| `__fmaf_rn` | `fma.rn.f32` | 精确 |
| `__fsqrt_rn` | `sqrt.rn.f32` | 精确 |
| `__frcp_rn` | `rcp.rn.f32` | 精确 |
| `rsqrtf` | `rsqrt.approx.f32` | 近似（CUDA 同名函数即如此） |
| `__fdividef` | `div.approx.f32` | 近似 |
| `__expf` | `ex2.approx.f32`（实参先乘 log2 e） | 近似 |
| `__logf` | `lg2.approx.f32`（结果乘 ln 2） | 近似 |
| `__sinf` / `__cosf` | `sin.approx` / `cos.approx` | 近似 |

**与计划的偏差（有意为之）**：计划原写「`sinf` 走 `sin.approx.f32`」，实现时**没有照做**。
`sinf` 与 `__sinf` 在 CUDA 里是两个精度档（前者 libdevice 精确实现，后者才是 approx），
把 `sinf` 映射成 approx 属于「静默降低精度」，与本项目一贯口径（KI-1 / KI-4 / KI-5：
宁可编不过，不要静默错值）冲突。故 `sinf` / `cosf` / `expf` / `logf` / `powf` 等**一律不收录**，
调用时明确报错：

```text
sinf 需要 libdevice 的精确实现，hacc 尚未内置；可改用近似内建（如 __sinf / __expf）或自行实现
```

要精确版得接 libdevice，属独立工作量。

**其它实现要点**：

- 映射在 `try_translate_math_call`（`src/device/il_to_llvm.cpp`），插在调用分派链
  `atomic → wmma → **math** → 无参内建 → 自定义 __device__ 函数` 的第三位。
- 声明在 coolrt `device_builtins.h` 的 `__COOLCC__` 段，且**不带 `__device__` 属性**
  （与 `__syncthreads` 一致）——它们是编译器内建，加属性反而会进设备函数表。
- 头里**只声明这 16 个**：未声明的名字得到前端 `identifier ... is undefined`；
  用户若自行声明（如 `#include <math.h>`），则命中上面的 libdevice 诊断。
- 未映射且确有声明的情况由 KI-5 的修复兜住（`调用了只有声明、没有定义的设备函数`）。

**验收**：`tests/golden/e2e/math_builtins.cu`（精确档 `==`、近似档容差 1e-4）+
`tests/golden/negative/unsupported_math.cu`（`sinf` 必须报 libdevice 错）。
反向验证：把 `kLog2E` 改成 1.0（`__expf` 不换算底数）→ 用例报
`__expf(1) = 2, want 2.71828175` 变红 ✅。

### T4 `__launch_bounds__`（0.5d）✅ **已完成**

原定目标只是「不报错、不静默出错」，实测后发现**连「不报错」都没做到**（见 §2.3）。

- ✅ coolrt `device_builtins.h` 补 `#define __launch_bounds__(...)`（两端可见，展开为空）
- ✅ 用例 `tests/golden/e2e/launch_bounds.cu`：单参 / 双参两种形态，真机数值校验，
  无设备时返回 77 SKIP
- ✅ **反向验证已做**：临时去掉该宏，用例在**编译阶段**失败（exit=1），不是静默跑错
- ❌ 映射到 PTX `.maxntid` / `.minnctapersm`：**不做**（`-O0`、不做寄存器压力优化，映射无收益），
  已列入 §5 Non-Goals
- ✅ 文档写明「提示被接受但完全忽略，无优化效果」

## 4. 顺序与工作量

```
T0 摸底（0.5d）
  └─ T1 模板 device 函数（1–2d）      ← 收益/成本比最高
       └─ T3 数学内建（1–2d）         ← 现实收益最高 ✅
            └─ T4 launch_bounds（0.5d）✅ 已完成
                 └─ T2 模板 kernel（2–4d，可砍）
```

合计 **约 5–9 天**，其中 T2 占 2–4 天且可整体砍掉，砍掉后约 3–5 天。

## 5. 明确不做（Non-Goals）

- **跨 TU 的模板实例共享** —— 与 [ADR 0007](adr/0007-module-granularity-per-tu.md) 的
  「设备函数不跨 TU」一致，不为此破例。
- **模板特化 / 偏特化 / 可变参模板** —— 一期只做最基础的单一类型参数模板。
- **`__launch_bounds__` 到 PTX 的映射** —— 见 T4，无实际收益。
- **精确 libdevice 数学库** —— 一期只做 approx 指令 + 容差测试。
- **为支持模板而引入 C++ ABI mangling 库** —— device 函数名只需模块内唯一，
  自己定一套简单后缀即可，不引入 Itanium mangling 的复杂度。

## 6. 开工前的 spike —— 已完成（2026-10）

T1 的「模板原型识别」spike 已做完，结论全部落地。**两处与立项预期相反**，留档备查：

| routine | `defno` | `region` | `is_template_function` | `is_prototype_instantiation` | 签名 |
| --- | --- | --- | --- | --- | --- |
| `twice`（原型） | 0 → 1\* | 0 → 1\* | **1** | **1** | `ret=15 p=15` |
| `twice<float>`（实例） | 0 → 1\* | 0 → 1\* | **1** | **0** | `ret=4 p=4` |
| `kt`（模板 kernel 原型） | 0 | 0 | **1** | **1** | `ret=1 p=7` |
| `k_tmpl`（普通 kernel） | 1 | 1 | **0** | 0 | `ret=1 p=7 p=2` |

\* 加 `--instantiate=used` 后的值。

1. **`--instantiate=used` 是前提**：不加时**实例也没有函数体**（`defno=0 region=0`），
   §2.1 结论 1「实例已是普通函数、现有管线完全能翻译」因此被推翻。
2. **可靠标志找到了**：`is_template_function && is_prototype_instantiation`。前者单独用
   会误伤实例，后者只有原型为 TRUE；且 `kt` 命中同一组合，不需要签名嗅探。
3. 教训与 C11 的 KI-4 同类：**立项时的「实例化已完成」只是看了签名、没看 body**。
   探针必须打到 `function_def_number` / `memory_region`，否则「能翻」是错觉。

## 7. 验收总则

1. 每个任务都要有 **e2e 真机用例**（不是只编过），并做反向验证确认会变红。
2. 新能力若触发未支持构造，必须 **fail loud 且给出源位置**，不得静默产出错误代码。
3. 不得降低现有 215 项测试的覆盖；`make check` 保持零 SKIP。
4. 每项完成时更新本文件的状态、CHANGELOG、README 的测试计数与 TODO 的 S2 条目。
