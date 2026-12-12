# hacc 一期（M0–M5）待决策清单（TODO）

> 范围：**一期 = M0–M5**——设备产物**止于 PTX**，主机桩 / 惰性注册 / `<<<>>>` 端到端跑通
> （见 [compiler-implementation-plan.md](compiler-implementation-plan.md) §2「分期」、§10 里程碑）。
> `--emit=cubin` + `ptxas` 属**后续阶段**，不在本清单。
> **ctxas 接线（M1）已完成**（2026-12-12）：`tests/CMakeLists.txt` 的 `hacc_add_ctxas_test()`
> 给 4 条 PTX 兜底各配一份语义校验 + 1 条负向注入；`make check` 360 → 365。细节见 `CHANGELOG.md`。
>
> 用途：记录一期**尚未拍板**的决策点，逐条闭环后转写进方案 / ADR。已拍板项见方案 §13。
> 勾选 `- [x]` 时，请在对应条目注明落地的方案章节或 ADR。
>
> 关联文档：[compiler-implementation-plan.md](compiler-implementation-plan.md)、
> [ADR 0001–0005](adr/)、[README.md](../README.md)、[AGENTS.md](../AGENTS.md)。
>
> **编号消歧（务必先读）**：本文件里并存两套「M5」编号，含义不同——
> - **里程碑 M5「稳定」**（方案 §10：诊断 / `--emit`/`-keep` / CI / 文档 / golden 回归）；
> - **实施项 M5.1–M5.4 = C7–C10**（循环 / `break`-`continue` / `switch` / 自定义 `__device__` 函数），
>   它们补的是 **ADR 0004 §S0「控制流」** 的缺口，**不是**里程碑 M5 的完成信号。
>
> 当前真实进度（2026-12-12 复核）：**M0–M4 完成**；C7–C10（M5.1–M5.4）、B9/B9-2 与 C11 前半完成；
> **C12（MMA / Tensor Core）A0–A5 全部完成，ADR 0008 已批准**——编译路径通（PTX 5 条 `wmma.*` + ptxas 汇编）、
> 真机数值验证通过（`D = A×B + C` 与 CPU 参考逐元素一致、`worst abs diff = 0`，
> 并做了「把 A/B 传反必须变红」的反向验证）、三条红线已登记 KI-3；
> **S2 进阶子集：T1（模板 `__device__` 函数）、T3（16 个 f32 数学内建）、T4（`__launch_bounds__`）已完成**，
> T2（模板 kernel）未开工，见 [s2-plan.md](s2-plan.md)；
> **C16 表只剩已否决的 `printf`；C36（安装面）已落地；ctxas 接线（M1）已完成** ——
> 最后一项让「没装 CUDA toolkit」的机器也能拦住 PTX 语义缺陷（那几条 ptxas 兜底此时只是 SKIP）；
> `make check` **365/365**、零 SKIP（`ctest -N` 实测 = 365；`make check` 的绿
> 不算证据，**有 uvm 时 `make check-strict` 退出码 0 才是「零 SKIP」的判据**）；
> **里程碑 M5 的阻塞项已清空**（C4 已落地；C5 决策为不设 CI、只用本地质量门）。
>
> **测试计数口径（2026-11-14 订正，别再改乱）**：下方各 C 条目里的绝对数记的是**当时**的
> 注册数。历史上做过一次机械替换，把多个条目的绝对数统一改成同一个值，于是出现
> 「`302/302`（269 → 274，+5）」这种自相矛盾。已按每条自带的 `a → b` **增量链**还原：
> 269→274→275→280→281→286→291→296→**301**（C32）→**302**（C34）→**303**（L7）→
> **306**（recursion 的 frontend/PTX/形态三条 + KI-4 栈验收）→ **311**（三目 S-2 的
> e2e 两条 + frontend/PTX/形态三条）→ **316**（自增/自减 S-3 的五条）→ **321**（二维数组 S-1
> 的五条）→ **331**（S-5 指针相减 5 条 + S-4 range-for 5 条）→ **335**（KI-3 红线 ②
> 对齐诊断：位置 + 文案 + 正向防误报 + entry 形态，共 4 条）→ **340**（C16 补遗：
> `__byte_perm` / `__funnelshift_l·r` 的 e2e + frontend + PTX + 形态，共 5 条）→
> **346**（C16 收尾：`atomicInc`/`atomicDec` 的 e2e build+run 2 条 + frontend/PTX/形态/ptxas 4 条，
> 共 6 条）→ **353**（cp.async：负向诊断 + frontend/PTX/形态/ptxas + e2e build+run，共 7 条）→
> **354**（C36 安装面：`install_layout` 1 条；EDG/LLVM 未开时记显式 SKIP）→
> **360**（64 位 / double 原子：frontend/PTX/形态/ptxas + e2e build/run，共 6 条）→
> **365**（ctxas 接线 M1：4 条产物各 1 条语义校验 + 1 条负向注入，共 5 条），
> 与 `ctest -N` 实测一致。
> **绝对数以本条为准**，条目里的增量保留原样。

---

## A. 阻塞开工（不拍板无法起 M0）

- [x] **A1 评审 ADR 0001–0004**：已定稿——ADR 0001–0004 与 0005 均为 `Accepted（已拍板）`。
- [x] **A2 前端集成接口与切 B 阈值**：**已定——一期只做阶段 A（IL 文件接口）**，阶段 B（回调）延后；
      IL spike 判据见方案 §5.2（`__global__`/`<<<>>>`/`threadIdx`/`__syncthreads` 及地址空间等关键属性缺失即判「表达力不足」）。
      **（M0 IL spike）** EDG 已按 ADR 0005 拉取并构建（`cpfe` 7.0）、IL 导出链路已打通
      （`cpfe --edg_base_dir … --g++ -N --il_display`，见 [`tools/il_spike/`](../tools/il_spike/README.md)）；
      **已核验（IL 落盘后全量检索）**：IL 有一等的属性表示（`attribute@…` 实体 + 实体
      `source_corresp.attributes:` 引用，含 `kind`/`family`/`name`/`arguments`）；
      **默认只保留 EDG 已知属性名**（如 `aligned`），未知属性被 `warning: unknown attribute`
      丢弃。**但已实测：EDG 构建期开关 `RECORD_UNRECOGNIZED_ATTRIBUTES=TRUE`
      （`host_envir.h`，零源码改动）即可让未知属性（含名字/参数）随 IL 传递并挂到实体上**——
      即 CUDA 存储/执行限定符以 `__attribute__((…))` 承载，在**阶段 A 内可行**；
      若要正式「注册属性族」，另有 `attribute.c` 的 6 步 recipe（需 EDG 源码补丁）。
      **已拍板：阶段 A 通过（不切阶段 B），(a)/(b) 取舍 = (a)**——EDG 构建期开启
      `RECORD_UNRECOGNIZED_ATTRIBUTES`（零源码补丁）。方案 §5.2 / [ADR 0001](adr/0001-edg-cpp-frontend.md) 已回写；
      **已实现**：`tools/il_spike/fetch_edg.sh` 注入该开关，`verify_attrs.sh` 实测通过；
      **CUDA 属性清单**已细化为契约文档 [`tools/il_spike/cuda-attributes.md`](../tools/il_spike/cuda-attributes.md)。
      （`cdisp` 二进制 IL 往返已查清：含任意 `__attribute__` 时 `cdisp` 断言崩溃，属 EDG 上游 bug，
      与本次开关无关；详见 spike README。）
- [x] **A3 `coolfe++` / `coolicc` 的形态**：**已定——独立可执行文件**，由 `hacc` driver 子进程编排
      （降低耦合、便于独立验证）。方案 §4/§5/§6.1 已回写。
- [x] **A4 前端↔设备端的中间产物切分与命名**：**已定——参考 nvcc、一期只保留基本集**
      （host 源 / 主机桩 / device 中间表示 / PTX；不产 cubin/fatbin/dlink）。方案 §6.3 已回写。
- [x] **A5 「EDG AST/IL → LLVM IR」衔接点的具体形态**：**已定——一期以 EDG IL 为交接物**
      （`coolfe++` 产 IL → `coolicc` 消费并降为 LLVM IR）；IL 结构留待 EDG 接入阶段。方案 §6.3 已回写。

## B. 一期接口 / 语义细节

- [x] **B1 默认 `-arch` 的确定方式**：**已定——三级优先**（2026-11-26 修正：第 2 级原来是
      「未给 `-arch` 就查设备」，**从未实现**，见下）。
      1. 用户显式 `-arch=sm_XY` → 直接用（最高优先级）。
      2. `-arch=native` → **探测本机设备**（`dlopen("libcuda.so.1")` + `cuDeviceGetAttribute`，
         见 `src/support/cuda_arch.cpp`），映射为 `sm_XY`。探测失败**报错退出**（显式要了就别静默降级）。
      3. 未指定 `-arch` → **回退默认 `sm_80`**，并向 stderr 打印提示。
      - **为什么第 2 级从「自动查」改成「`native` 显式请求」**：B7 要求「同一源码 → 同一产物，
        保证 golden 回归可复现」。自动探测会让同一份源码在不同机器上产出不同 PTX，而下游
        （如 coblas）会把 PTX **内嵌进库分发** —— 构建机环境会悄悄混进产物。写成 `native`
        把选择变成显式的。代价是「有卡但不给 `-arch` 时仍是 sm_80」，所以第 3 级的**提示变得必须**。
      - **历史：第 2 级与第 3 级的提示此前都不存在**（2026-11-26 查清）。`pipeline.hpp` 里
        `arch = "sm_80"` 是**硬编码默认值**，`hacc/src` 全仓没有查设备的代码（hacc 不链 coolrt），
        也没有任何回退提示。后果是**所有人都在不知情地用 sm_80 编**，而 sm_80 的 PTX 在新卡上
        照样能跑 —— 340 个测试、bench、coblas 全套都是绿的。**是被 coblas 新加的
        `coblasGetProperty(COBLAS_PROPERTY_COMPILED_SM)` 查出来的**（那个小功能当天立功）。
      - **本机实测**：`-arch=native` → `sm_89`（RTX 4060）；未指定 → sm_80 + 提示；
        `CUDA_VISIBLE_DEVICES=""` 时 `-arch=native` → rc=2 且不产生产物。
      - **性能实测：换成 sm_89 后 coblas 的 SGEMM/HGEMM 各档差异 <0.2%**（四个尺寸两两对比）。
        也就是说这次修的是**正确性与可观测性，不是性能** —— 现有内核是朴素的 CUDA core /
        wmma m16n16k16 实现，没用到 sm_89 特有指令。**别指望换 arch 提速**，以后真要用
        tf32 / async copy / 更大 mma 形状时才回来受益。
      - ⚠️ `docs/compiler-implementation-plan.md` §7 检查项 3 与实际不符（该文档**需人工批准**，
        本轮未改）：它写的是「回退默认 sm_80 并提示，编译期查设备为尽力而为」，而实际上查设备
        是 `-arch=native` 显式触发。**需人工批准后同步**。
      - `sm_XY` → NVPTX `-mcpu=sm_XY` + 对应 PTX ISA 版本（方案 §6.1）。
- [x] **B2 内核名 / mangling 规则**：**已定——`extern "C"` 直用原名；C++ 链接用 Itanium ABI mangling + `_hacc_k_` 前缀**。
      - `extern "C" __global__ void foo(...)` → 符号名 **`foo`**（原名，不加前缀；符合 `extern "C"` 语义）。
      - `__global__ void foo(...)`（C++ 链接）→ **`_hacc_k_<Itanium-mangled>`**，如 `_hacc_k__Z3foov`。
      - **不自造 mangling**：复用 Itanium ABI（经 LLVM 的 mangle/demangle，C1 已链 LLVM 19）；
        `_hacc_k_` 前缀隔离命名空间，避免与主机普通符号撞名。
      - **三处同名、同一来源**：PTX `.entry` 名 = 主机注册名（`coolModuleGetFunction`）= 主机桩引用名，
        由 `coolfe++` 在 IL 中标注（`cool_symbol_name` 或等价字段），`coolicc` 与主机生成器都读它。
      - **约束**：同一 TU 内内核名唯一（[ADR 0003](adr/0003-host-stub-fatbin-registration.md)）；跨 TU 一期不支持（见 C3）。
      - **确定性**：同一源码 → 同一名字，保证 golden 回归可复现。ADR 0003「命名约束」段已同步。
- [x] **B3 参数按值物化生成细则**：**已拍板（分两步）**——见 [ADR 0003](adr/0003-host-stub-fatbin-registration.md)「语义对齐要点」段。
      **B3-a（标量，已定）**：① **临时量命名**——`haccLaunch` 模板参数 `Args... args` 按值传入，
      本身即具名临时，`void* argv[] = {(void*)&args...}` 仅取地址；**不生成显式命名临时**（隐式已满足，
      显式需改写器介入且无收益）。② **求值顺序**——遵循 C++ 函数调用规则（C++17 起未指定），但 `argv`
      仅取已构造形参地址，无副作用/顺序依赖，故不影响语义。③ **生命周期**——按值形参覆盖整个
      `haccLaunch` 调用（含 `coolLaunchKernel`）。
     **B3-b（聚合/向量）——✅ 已完成（M3.0）**：主机侧 `haccLaunch` 对 POD 聚合（如 `int3`）已可编译；
     设备侧 `il_to_llvm` 已支持聚合参数（M3.0）。三处协同已落地——① coolrt 提供向量类型
     （`float2/3/4` 等，提交 `f3cfbdd`）；② 向量类型映射为 LLVM `<N x T>`（PTX `ld.param.v4.f32`）；
     ③ 聚合参数 PTX ABI 经 spike 确认为 **byval**（NVPTX 自动发射，无需拆解）。e2e 真跑通过
     （`vectorType OK: 110.000000`）。
- [x] **B4【跨项目】默认流语义 × coolruntime `COOL_STRICT_DEFAULT_STREAM`**：**已定 —— `NULL` = CUDA legacy 默认流，不引入该开关**（coolruntime 的 ADR 0005 `docs/adr/0005-default-stream-semantics.md`：与所有 blocking 流隐式同步，不支持 per-thread 默认流，该开关自 P2 起从未存在，决定不引入）。
      因此 hacc 生成 `<<<>>>`（`stream=NULL`）的行为**等同 nvcc 默认编译结果**，符合预期。
- [x] **B5 `dim3` 等类型的来源**：**已定 —— `dim3` 由 coolrt 公开头（`cool_types.h`）唯一提供**。
      - hacc 的 `hacc_runtime.h` **只消费不定义**：显式 `#include <cool/cool_types.h>` 声明依赖，
        并加 `static_assert(std::is_trivially_copyable<dim3>)` 锁住「按值传 C ABI」的前提。
        （此前是靠 `cool_runtime_api.h` 间接拿到的隐式依赖。）
      - 依据：`coolLaunchKernel(kernel, dim3, dim3, ...)` 的 grid/block 按值传递，两侧必须是同一
        类型（ODR / ABI 一致性）；另立同义类型在 C++ 下 ODR 冲突、在 C 下成为两个不兼容结构体。
      - 顺带补齐 **CUDA 兼容的 `dim3(x,y,z)` 构造函数**（coolrt 侧，默认各维为 1）；设备侧仍按
        12 字节聚合传参，ABI 不变。
      - 验证：coolrt `test_dim3`（构造 / 默认值 / ABI / 非聚合）、hacc `e2e_hacc_dim3_ctor_build`
        / `_run`（真机 `dim3Ctor OK`）；`make check` coolrt **9/9**、hacc **139/139**。
      - 已知限制（不是 B5 引入的）：`<cstdio>` 等 C++ 包装头会拉进 libstdc++ 的 `c++config.h`，
        EDG 不认其中的 `__has_builtin(...)` → 前端成片报错。写 `.cu` 请用 `<stdio.h>` 等 C 头。
- [x] **B6 惰性注册的生命周期 / 回收 → 已定：进程级不卸载**（ADR 0007「生命周期」段给了理由，
      这里补实现侧确认 + 防回归）：
      - `hacc_runtime.h` 没有 `coolModuleUnload`、没有静态析构；句柄槽位是裸 `static coolModule_t`
        （POD），**不得**包成带析构函数的 RAII 类型——那会把静态析构顺序竞态重新引进来。
      - 防回归：`unit_stub_gen` 断言生成的桩既不含 `coolModuleUnload` 也不含 `atexit`
        （已做反向验证：把断言对象换成输出中确实存在的串 → 报「实际 2 次」变红）。
      - 附带记录 `resolve_module` 的失败语义：载入失败后 once 已 fired、**后续不再重试**，
        即「进程启动时驱动未就绪」在该进程内无法自愈（须重启进程）。这是有意的取舍。
      - **将来若要显式释放**：提供独立 API 让调用方主动调，别挂静态析构。
- [x] **B7 `--emit` / `-keep` 的产物集与命名**：**已定稿**（对应可观测性目标 G5）。
      - 命名（基于输入 stem，与 `-o` 无关）：`<stem>.hacc.il`（EDG IL）/ `.hacc.cpp`（前端 host 源，
        **未拼桩**）/ `.hacc.stub.cpp`（主机桩）/ `.hacc.gen.cpp`（桩 + host，主机编译输入）/ `.ptx`。
      - 行为：成功默认删除、`-keep` / `--keep` 保留并列出；**失败始终保留并列出清单**；
        `--keep-dir <d>` 指定目录（默认当前工作目录）。
      - `--emit=` 统一解析，未知值明确报错（`可选：exe / ptx / il / host`）。
      - 顺带修复：拼桩不再就地覆盖 `<stem>.hacc.cpp`（此前 `-keep` 看不到前端原始输出）。
      - 顺带重构：`take_value_option` 抽出 `take_prefixed_value`，CCN 11 → 7。
      - 新增 11 个 CLI 测试（`cli_keep_*` / `cli_default_clean_*` / `cli_failure_keep_*` /
        `cli_emit_ptx_keep_*` / `cli_emit_unknown_*`）；`make check` **137/137**。
- [x] **B8 主机编译器 / 链接器选择**：**已定——默认 `g++`，可用 `--host-cxx <path>` / `--host-cxx=<path>` /
      `$HACC_HOST_CXX` / `$HACC_GXX`（旧名兼容）覆盖；`clang++` 已验证可编**（`e2e_hacc_host_cxx_clang_build`）。
      - 解析收敛到 `src/support/toolchain.cpp`（`resolve_host_cxx`），避免 driver 与前端两处各自
        解析导致优先级漂移。
      - **前端系统头探测固定优先 `g++`**，与主机编译器解耦：EDG 的 `--g++` 模式按 GCC 语义解析，
        而 clang++ 的 resource-dir 内建头（`stddef.h` 等用 `__has_feature` / `__building_module`）
        会让 EDG 成片报错（实测 55 个错误、`size_t` undefined）。宿主编译器仅作 g++ 缺失时的回退。
      - 可观测性：stderr 打印 `hacc: 主机编译器 = <path>`；失败阶段名带编译器
        （`主机编译（clang++）失败: ...`）；显式空值 fail loud。
      - 验证：`unit_toolchain`、`e2e_hacc_host_cxx_missing` / `_empty`（WILL_FAIL）、
        `e2e_hacc_host_cxx_clang_build` / `_clang_run`（真机 `vectorAdd OK`）；`make check` **126/126**。

- [x] **B9【跨项目·coolrt P5.1 暴露】位运算符 `<<` `>>` `&` `|` `^` `~`** —— **已完成**。
      coolrt 已声明 `atomicAnd` / `atomicOr` / `atomicXor`，hacc 也已能映射到
      `atomicrmw and/or/xor` → `atom.global.{and,or,xor}.b32`，但 `il_to_llvm` 的表达式翻译
      （M1.2.3）原本只覆盖「算术 / 比较 / 赋值 / 取址 / 解引用 / 转换」，**位运算符一个都没有**。
      后果很具体：用户写不出 `atomicOr(&flag, 1u << tid)` 这种最常见的用法，只能传字面量
      或已算好的变量 —— P5.1 的 e2e 用例原本就是这么写的，编译报
      「不支持的运算符」后才改成常量。

      **实现（EDG 的实际命名与最初假设不同，这里记下以免下次再猜）**：
      - `eok_and` / `eok_or` / `eok_xor`（**不是** `eok_bitand` / `eok_bitor`）
      - `eok_shiftl` / `eok_shiftr`（**不是** `eok_shl` / `eok_shr`）
      - `eok_complement`（**不是** `eok_compl`）
      - 新增 `OpClass::Bitwise` + `is_bitwise_operator()` + `emit_bitwise_binop()` +
        `translate_bitwise()`；`~` 走 `translate_unary` 的独立 case。
      - 右移按符号性分派：有符号 `ashr`、无符号 `lshr`；左移 `shl` 不分符号。
      - 顺带把 `classify_operator` 里那串 `||`（一元运算符判断）抽成 `is_unary_operator()`，
        否则加 `Bitwise` 分支会把圈复杂度顶过门限 10。
      - 浮点操作数直接报错（与 C 一致），不做隐式截断。

      **测试**：`tests/golden/e2e/bitwise.cu`，16 项数值断言 + 6 条 PTX 指令断言
      （`and.b32` / `or.b32` / `xor.b32` / `shl.b32` / `shr.s32` / `shr.u32`）。
      `or` 的断言必须写成 `(^|[^x])or\.b32` —— `xor.b32` 含子串 `or.b32`，不加边界会误判。
      变量一律掺入 `threadIdx.x`，否则常量折叠后 PTX 里根本不出指令，断言就成了空转。
      `make check` **183/183**。

      **B9-2（同一轮补完）**：复合赋值 `+= -= *= /= %=` `<<= >>= &= |= ^=` 与
      **逻辑非 `!` 的语义错误**。

      先做了 spike 才动手，因为「EDG 会不会把 `a += 1` 降级成 `a = a + 1`」是未知的。
      实测答案是**不会**：IL 里保留 `eok_add_assign` / `eok_or_assign` 等节点，
      所以此前 `x += 1` 会直接撞「不支持的运算符」。同一份 IL 还暴露了两件事：
      - 逻辑非在 IL 里是 `eok_not(eok_bool_cast(x))`，而 `eok_bool_cast` 当时完全没处理；
      - `bool` 类型不是独立 kind，而是 `int_kind=char` + `bool_type=TRUE`（映射为 i8）。

      **逻辑非的旧实现是错的**：`eok_not` 落到 `translate_unary` 的 `default` 分支走
      `CreateNot`（按位取反），`!0` 得 -1、`!5` 得 -6 —— 对任意非零输入恒为非零，
      与逻辑非完全相反。它没被暴露是因为 `!x` 前面总套着不被识别的 `eok_bool_cast`，
      编译先失败了，压根走不到 `eok_not`。现在两者合成 `emit_logical_or_bool`：
      先 `to_i1` 归一再按需取反，最后扩回目标类型。

      **复合赋值**不展开成 `a = a op b`，而是「算一次地址 → load → 运算 → store」，
      这样 `p[i++] += 1` 这类左值只求值一次。基础算子映射拆成算术/位运算两个小函数
      （合起来 10 case + default 会顶到 CCN 11）。

      **测试**：`tests/golden/e2e/compound_assign.cu`，21 项数值断言 + 4 条 PTX 断言
      （`and` / `or` / `xor` / `shr.s32`）。PTX 只挑不容易被优化改写的：`b <<= 2` 会被
      LLVM 化成 `add b, b`、`a /= 4` 会被化成移位，硬断言这些会误报。
      中间结果全部写进 `out[]` —— spike 里吃过亏：kernel 若被代数化简成
      `a + ~a = -1`，整条依赖链会被折叠成一条 `mov`，断言就测了个寂寞。
      `make check` **191/191**。

      当初未覆盖的两项**已完成**（C11 前半）：指针复合赋值（`eok_padd_assign` /
      `eok_psubtract_assign`，即 `p += i`）与 `&&` / `||`（`eok_land` / `eok_lor`，**含短路**）。
      见 CHANGELOG 对应条目与 `tests/golden/e2e/logical_ptr.cu`。

## B'. 里程碑实施（M1）

- [x] **M1.1 设备后端（LLVM IR → PTX）**：**已实现**——`coolicc` 接入 LLVM/NVPTX（`-DHACC_WITH_LLVM=ON`，
  系统 LLVM 锁 19.x，见 C1），支持 `--emit=ptx` / `-arch=sm_XX` / `-o`；golden 测试
  `golden_device_empty_kernel`。见 CHANGELOG。
- [x] **M1.2.0 前端（`.cu` → EDG IL）**：**已实现**——`coolfe++` 以子进程调 `cpfe` 产出
      二进制 IL（`-o`）+ 人类可读文本 IL（`--il_display`）；`-DHACC_WITH_EDG=ON` 注入默认路径。
      测试：`unit_edg_invoke`、`golden_frontend_empty_kernel[_text]`。见 CHANGELOG。
- [x] **M1.2.1 设备端 IL 读回（`.cil` → routine 列表）**：**已实现**——`coolicc` 新增 `--emit=il-list`，
      链接 EDG 前端库（`-DHACC_WITH_EDG=ON`）用 `il_read` 读回二进制 IL，列出 file scope 的 routine
      并标记内核（`cool_global` 属性）。新增 `src/device/il_read_backend.{hpp,cpp}`（EDG 适配层，
      EDG 类型不外泄）与未启用 EDG 时的 stub；测试：`golden_device_il_list_empty_kernel`。见 CHANGELOG。
- [x] **M1.2.2 EDG IL → LLVM IR（最小内核）**：**已实现**——`coolicc` 新增 `--from-il`，把 EDG
      二进制 IL（`.cil`）翻译为 LLVM IR 并发射 PTX。新增 `src/device/il_to_llvm.{hpp,cpp}`（EDG 适配层，
      同时 include EDG 与 LLVM 头，对外只暴露 hacc 类型）与未启用 EDG/LLVM 时的 stub；一期只处理带
      `cool_global` 属性的**无参内核**，建空 `Function`（调用约定 `ptx_kernel`，属性 `nvptx-kernel`）。
      测试：`golden_device_il_to_ptx_empty_kernel`（`.cu` → `.cil` → PTX）。见 CHANGELOG。
- [x] **M1.2.3 EDG IL → LLVM IR（标量参数 + 简单语句）**：**已实现**——`coolicc --from-il` 的翻译器
      扩展到标量参数与简单语句（赋值/算术/比较/`if`/`return`/声明/初始化），类型覆盖
      `tk_integer`（i8..i64）/ `tk_float`（float/double）/ `tk_pointer`（ptr）；未覆盖构造 fail loud。
      测试：`golden_frontend_scalar_kernel`、`golden_device_il_to_ptx_scalar_kernel`。见 CHANGELOG。
- [x] **M1.2.4 EDG IL → LLVM IR（内建变量 + `__syncthreads`）**：**已实现**——`coolicc --from-il` 的
      翻译器新增内建变量成员访问（`threadIdx.x` 等 → `llvm.nvvm.read.ptx.sreg.*`）与内建函数调用
      （`__syncthreads` → `llvm.nvvm.barrier0`），按名字识别。`coolfe++` 定义 `-D__COOLCC__` 并自动
      探测 gcc 系统头（`--sys_include`），支持 `.cu` `#include <cool/cool_runtime.h>`（COOLRuntime
      运行时头，`HACC_COOLRUNTIME_DIR` 定位）。测试：`golden_frontend_tid_kernel`、
      `golden_device_il_to_ptx_tid_kernel`（校验 `%tid.x` / `%ctaid.x` / `bar.sync`）。见 CHANGELOG。
- [x] **M1.2.5 端到端（`.cu` → PTX，`hacc` driver 编排）**：**已实现**——`hacc` driver 接入真实流水线，
      解析 `-o` / `-I` / `-arch=sm_XX` / `-keep` / `--emit=ptx`，以子进程编排 `coolfe++`（`.cu` → EDG IL）
      与 `coolicc`（IL → PTX）。子工具按 `argv[0]` 同目录定位（`$HACC_COOLFE` / `$HACC_COOLICC` 可覆盖）。
      新增 `src/driver/pipeline.{hpp,cpp}` 与 `src/support/process.{hpp,cpp}`。测试：`e2e_hacc_scalar_kernel[_ptx]`、
      `e2e_hacc_tid_kernel[_ptx]`。见 CHANGELOG。
- [x] **M1.2 EDG IL → LLVM IR**：**已完成（M1.2.0–M1.2.5）**——见
      [m1.2-il-to-llvm-plan.md](m1.2-il-to-llvm-plan.md)。核心结论：EDG IL 是**内存树**（非文本契约），
      采用**链接 EDG 前端库、内存遍历 IL**（官方「逐函数翻译后丢弃」路径）；阶段 A 的「IL 文件」是
      **二进制 IL**（`il_read` 读回），非文本解析。
      **已拍板**：① `coolicc` 直接链接 EDG 库；② IL 文件 = 二进制 IL；③ 翻译核心 = 独立库
      （`src/device/il_to_llvm/`）；④ **IL 须能 dump 成人类可读**（`cdisp` 对含属性 IL 崩溃，
      改用 `coolfe++` 落文本 + 自建 `hacc-il-dump`，见方案 §7.1）。
      字段级参考见 [edg-il-reference.md](edg-il-reference.md)（§5.5 标量参数、§5.6 内建变量/`__syncthreads`）。
- [x] **M2 主机路径（桩 + 内嵌映像 + `<<<>>>` 改写）**：**已完成（M2.0–M2.4）**——见
      [m2-host-path-plan.md](m2-host-path-plan.md)。目标：让 `__global__` + `<<<>>>` 的源码经 hacc
      编译后在 coolrt 上跑通。关键设计：① `<<<>>>` 在**词法层改写**为 `haccLaunch(...)`（纯文本变换，可独立单测）；
      ② host 源 = **改写后源码**（不需 EDG 代码生成，`__global__` 等由运行时头提供；**但须剔除 `__global__` 函数体**，见方案 §8.2）；
      ③ 主机桩 + 内嵌 PTX 映像 + 惰性注册（`hacc_runtime.h` 收敛公共逻辑，对齐 ADR 0003）；
      ④ driver 编排 `g++` 主机编译与链接。
      **已实现**：M2.0 改写器（`src/host/launch_rewrite`）→ M2.1 `coolfe++` 产 device 改写源喂 cpfe →
      M2.2 运行时头落定 + 桩生成器（`src/host/stub_gen`）→ M2.3 driver 编排主机编译（`--emit=exe` 默认）→
      M2.4 指针算术（`eok_padd`/`eok_psubtract` → GEP）+ 真 vectorAdd e2e。
      **验证**：本机 RTX 4060 上 `hacc vector_add.cu -o exe` 后运行输出 `vectorAdd OK: 256 elements verified`；
      全量 33/33 测试通过。见 CHANGELOG。
- [x] **M3 子集 S0 完成（`__shared__` / `__constant__` / 向量类型 / `dim3`）**：**已完成（M3.0 / M3.1 / M3.2 / M3.3 / M3.4 / M3.5 全部完成）**——见
      [m3-subset-s0-plan.md](m3-subset-s0-plan.md)。目标：补齐 S0 子集中 M1/M2 未覆盖的部分。
      分步：**M3.0 向量类型 + 聚合参数 ABI（✅ 已完成，承接 B3-b）** → **M3.1 `__shared__`（addrspace(3)，
      纯设备侧）（✅ 已完成）** → **M3.3 `dim3` 设备侧（✅ 已完成：3 分量聚合 → struct，修正 12 字节 ABI）** →
      M3.4 诊断格式（源位置）（✅ 已完成：`<文件:行>: <成因>`，见 CHANGELOG）→ **M3.2 `__constant__`
      （✅ 已完成：addrspace(4) + 主机侧符号拷贝，coolrt 已有 `coolMemcpyToSymbol`，无需降级）** →
      **M3.5 samples + 边界用例（✅ 已完成：`samples/` 5 个示例 + CTest 回归；边界用例随 M3.4 落地）**。
      **待确认**：① ~~coolrt 是否新增向量类型~~（已定：新增，提交 `f3cfbdd`）；② ~~coolrt 是否新增
      `coolMemcpyToSymbol`~~（已定：**已有**，M3.2 按完整方案落地）；③ ~~聚合参数 PTX ABI~~（已定：byval，spike 确认）；④ ~~`dim3` 与 `uint3` 关系~~
      （已定：3 分量统一映射为 struct `{T,T,T}`，2/4 分量才走向量 `<N x T>`；见 M3.3）；
      ⑤ ~~诊断格式（C6）~~（已定：`<文件:行>: <成因>`，见 M3.4）。
- [x] **M4 子集 S1（原子 / `__threadfence` / 设备全局 `__device__` / `__restrict__`）**：**M4.0–M4.6 全部完成**——见
      [m4-subset-s1-plan.md](m4-subset-s1-plan.md)。目标：补齐 S1 子集（[ADR 0004](adr/0004-cuda-cpp-subset-scope.md) §S1）。
      分步：**M4.0 属性契约扩展（`cool_restrict` / `cool_device` 变量 + 探针）（✅ 已完成：`verify_attrs.sh` 实测 exit 0）**
      → **M4.1 设备全局 `__device__` 变量（addrspace(1)）（✅ 已完成：golden + e2e 通过，`make check` 73/73）** → **M4.2 `__restrict__`（→ `noalias`）（✅ 已完成：IR 层 golden + e2e 通过，`make check` 81/81）** → **M4.3 `__threadfence*`（→ `llvm.nvvm.membar.*`）（✅ 已完成：PTX golden + e2e 通过，`make check` 88/88）**
      → **M4.4 原子内建（`atomicAdd` 等 → LLVM `atomicrmw`/`cmpxchg`）（✅ 已完成：8 条 PTX golden + 128 线程竞争 e2e，`make check` 100/100）** → **M4.5 指针地址空间传播（`cool_address_space(n)` → 指针类型地址空间）（✅ 已完成：golden 断言 `st.shared`/`ld.shared` + 未标注参数仍走 `cvta.to.global`，e2e 真机通过，`diag_address_space_invalid` 锁住非法取值，`make check` 119/119）** → **M4.6 samples + 边界用例（✅ 已完成：`atomic_reduce` / `device_global` / `threadfence` 三个示例 + `diag_device_var_in_kernel` / `diag_atomic_type_unsupported` 两个 fail-loud 用例，`make check` 112/112）**。
      **M4.7 `cool*` 内存/流 API 混用验证（✅ 已完成：`samples/stream_launch.cu`——默认流 + 自定义流交替启动、`coolStreamSynchronize`、句柄复用，与同步 `coolMemcpy` 混用；四参数启动与 `haccLaunch` 透传机制早已具备，但此前 samples/e2e 无任何 stream 覆盖，属「实现了没人验证」；`make check` 170/170）**。
      **推荐顺序**：先做无 coolrt 依赖的 M4.0/M4.1/M4.2，再跨项目做 M4.3/M4.4。
      **待确认**：① ~~NVVM atomic intrinsic 的具体名字/签名（LLVM 19 NVPTX，需 spike）~~（已决：**改走原生 `atomicrmw`/`cmpxchg`，不用 NVVM atomic intrinsic**——后者只有 `.cta`/`.sys` 两种作用域、无 `.gpu`，表达不出 CUDA 默认的 device scope；实测映射见 [m4-subset-s1-plan.md](m4-subset-s1-plan.md) §3.5）；② ~~**指针地址空间传播范围**：是否需在一期完整区分 global/shared/local。~~（已定：**M4.5 已实现**——按 `cool_address_space(n)` 显式标注传播 0/1/3/4/5，未标注保持 generic，非法值 fail loud；见 [m4-subset-s1-plan.md](m4-subset-s1-plan.md) §3.6）；
      ③ ~~coolrt 侧内建声明（原子/`__threadfence`/`__restrict__`）由谁改~~（已定：**已由 coolruntime 完成**，`cool_restrict` / `__threadfence*` / 原子内建三笔声明已提交并推送）；④ ~~`__device__` 变量主机侧访问~~（✅ 已完成：coolrt 侧 `coolMemcpyFromSymbol` 对齐 `cudaMemcpyFromSymbol`；hacc 侧预扫描收集 `__device__` 变量（排除 `__device__` 函数）、主机桩生成 `coolSymbolDesc` + To/From/取址三包装、`launch_rewrite` 改写三组 API，未知符号保持原样；回归 `tests/golden/e2e/device_symbol_readback.cu` + `test_launch_rewrite` 19–23 + `test_stub_gen` 3c）；
      ⑤ ~~原子内建一期覆盖的类型范围~~（已定：**int / unsigned int / float**；其余类型无重载、编译期报错，由 `diag_atomic_type_unsupported` 锁住，防止类型被悄悄泛化）。

## C. 工程 / 流程

- [x] **C1 LLVM 版本获取与锁定**：**已定——用系统 LLVM，锁定 19.x**。
      EDG 走 `FetchContent` + 固定 commit（[ADR 0005](adr/0005-licensing-and-edg-distribution.md)）；
      **LLVM 用系统包**（`find_package(LLVM 19 REQUIRED CONFIG)`，经 `LLVMConfig.cmake`），
      **不**走 `FetchContent`（LLVM 构建过慢、体积过大）。
      - **锁定版本：LLVM 19.1.7**（本机实测：`llvm-config-19 --version` = `19.1.7`，
        `clang --version` = `Debian clang version 19.1.7`；`--targets-built` 含 **NVPTX**；
        `LLVMConfig.cmake` 位于 `/usr/lib/llvm-19/lib/cmake/llvm/`）。
      - **CMake 约定**：`find_package(LLVM 19 REQUIRED CONFIG)`；用 `LLVM_DIR` 或
        `llvm-config-19` 定位；要求 `LLVM_TARGETS_TO_BUILD` 含 `NVPTX`（否则报错退出）。
      - **CI / 环境**：镜像预装 `llvm-19-dev`（含 NVPTX）；版本不符时给出清晰报错。
      - 与方案 §12「LLVM/EDG 版本漂移」缓解一致（固定版本 + CI 锁定）。
- [x] **C2 命名 / 路径一致性**：**已定——统一为 `include/coolcc/`**；文档与骨架已同步（运行时头 `include/coolcc/hacc_runtime.h`）。
- [x] **C3 多 `.cu`（多 TU）→ 已支持**：`hacc a.cu b.cu -o prog`，每个 `.cu` 独立走
      「前端 → PTX → 桩」，最后一次性主机编译链接成**一个**可执行文件。
      [ADR 0004](adr/0004-cuda-cpp-subset-scope.md) 只排除 RDC / 跨 TU 设备函数链接，
      WPC 多 TU 本来就该支持——之前只是 driver 的 `PipelineOptions` 只有单个 `input_path`。
      - 实现要点：每个 TU 派生一份 opts 副本、只改 `input_path`，于是所有 `<stem>.hacc.*`
        路径推导天然按 TU 分开；桩逐 TU 生成，链接只做一次。
      - **两条硬限制都会报错**（不静默产出）：① 只支持 `--emit=exe`（ptx/il/host 的产物是
        每文件一份，一个 `-o` 表达不了）；② 输入不能同名（中间产物按 `<stem>` 命名会互相覆盖）。
      - **设备侧限制不变**（ADR 0007）：每个 TU 一个 module，内核只能在自己那个 TU 里启动；
        跨 TU 调用内核需要链接期合并设备映像（RDC 级），一期不做。所以多 TU 的用法是
        「设备代码按 TU 分组，主机侧用普通 C++ 函数互调」——`multi_tu_a.cu` / `multi_tu_b.cu`
        就是这个示范。
      - 验证：`e2e_hacc_multi_tu_run` 真机 `multiTU OK: A=11 B=22`（两个 module 各自载入），
        加两条负向用例锁住上面两个报错。
- [x] **C4 跳过机制 → 已完成；「与 nvcc 运行结果对照」仍是可选、未做**：
      核心目标不变：**不让「跳过」伪装成「通过」**。
      - 新增 `tests/golden/e2e/gpu_state.cu`：枚举到设备 → 0；**有 `/dev/nvidia0` 却枚举不到
        设备 → 1（FAIL，不再是 SKIP）**；连设备节点都没有 → 77（SKIP）+ 醒目 WARNING。
        判定用「设备节点在不在」而非错误码 —— cuInit 失败返回 999，与「压根没卡」未必能靠
        错误码区分，而 `/dev/nvidia0` 由驱动/toolkit 注入、与 uvm 是否加载无关。
      - **三条分支都有回归**：`e2e_hacc_gpu_state`（真实）、`..._no_device`、`..._init_fail`，
        后两条靠 `HACC_GPU_STATE_FAULT=n|i` 注入 —— 真机故障不可按需制造，不注入就等于没测。
      - `make check` 末尾汇总 `⚠ N 个测试被 SKIP —— 「全部通过」不含这些用例` 并给 uvm 排查命令；
        新增 **`make check-strict`**（SKIP 即失败），供有 GPU 的本机复验。两者都实测过。
      - **未做**：「与 nvcc 运行结果对照」（方案 §11 标为可选）。需要 nvcc 环境，且与现有
        「真机 e2e + CPU 参考比对」重复度较高；若引入，建议单独排期并限定用例范围。
- [x] **C5 hacc 的 CI 形态 → 决策：不做 CI，质量门只在本地**：GPU 前置（`nvidia_uvm`）不适合
      托管 runner，EDG（~853MB）也不该每次重拉，单人本地推进时 CI 收益低于维护成本。
      质量门收敛到本地入口（`make check` / `make check-strict` / pre-commit 的 `project-check`），
      并在 README「质量门（仅本地，不设 CI）」段写清判定标准：**绿 + 零 SKIP 才算过**，
      绿但有 `⚠ N 个测试被 SKIP` 不算全过。
      **若将来要接 CI**，最小路径：只跑 `fmt-check + ccn + build + test`，无 GPU 时接受 SKIP 但
      必须把警告打出来；GPU 用例留给本地 `check-strict`；EDG 用镜像预装而非每次拉取。
- [x] **C6 面向教学的诊断格式**：**已定——`<文件:行>: <成因>`**（M3.4 落地，见 CHANGELOG）。
      原条目待定的「阶段 / 源位置 / 成因」中，源位置固定为 `<文件:行>`，成因由各 `diag_*` 用例
      逐条锁住（`diag_position_bad_op` / `diag_position_bad_shared` / `diag_address_space_invalid` /
      `diag_atomic_type_unsupported` 等）。「阶段」目前只出现在 driver 的 stderr 前行
      （B8 的 `hacc: 主机编译器 = <path>`、`主机编译（clang++）失败: …`），未进入 `diag_` 格式；
      若要统一成 `<文件:行>: <阶段>: <成因>` 需另立条目，不属 C6 的原始范围。
- [x] **C7 ADR 0004 的 S0「控制流」与实现不符 → 已按路线 ② 补实现（M5.1 完成）**：ADR 0004 §S0 写明
      「语言子集：…控制流…」，而当时 `src/device/il_to_llvm.cpp` 的 `translate_statement` 只覆盖
      `block / expr / decl / init / if / return / empty`——**`while` / `for` / `switch` 全不支持**；
      旁证是 9 个 samples 的内核体内零循环（`for` 只在主机侧 `main()`）。
      **已完成**：`stmk_while` / `stmk_for` / `stmk_end_test_while` 三种循环已降级到 LLVM IR（M5.1），
      `translate_statement` 同时改为查表分派；`make check` **147/147**、零 SKIP。
      负向用例 `diag_unsupported_while` 随功能实现删除（正向覆盖由 `golden_*_loop_forms` 承担）。
      详见 CHANGELOG 的 M5.1 条目。
- [x] **C8 循环控制 `break` / `continue` → 已完成（M5.2）**：`break` 与 `continue` 被 EDG 降为
      `stmk_goto` + `stmk_label`（实测：`k_for_break` 的 IL 里两者成对出现）。实现方式：
      `KernelContext::labels`（label 实体 → LLVM `BasicBlock`）按需建块，前向/后向跳转都成立。
      **关键验证**：`continue` 必须跳 increment 块而非循环头（否则 `i` 不增 → 死循环），
      PTX 实测 `bra $L__BB1_4` 且 `BB1_4` 即 `add.s32 %r6, %r6, %r5`；真机 e2e `loopCtrl OK`。
      `make check` **153/153**。负向用例 `diag_unsupported_break` 随实现删除。
- [x] **C9 `switch` → 已完成（M5.3）**：case 标签在 EDG IL 里是 `stmk_switch_case` 语句，其后同链语句
      即该 case 的 body —— 「顺序执行」天然就是 fallthrough。实现：`KernelContext::case_blocks`
      （case-entry 实体 → BasicBlock）由 `stmk_switch` 预建，`emit_switch_dispatch` 生成比较链，
      `stmk_switch_case` 切插入点。真机 e2e 已验证 case 合并 / fallthrough / default 三种形态。
      `make check` **160/160**。负向用例 `diag_unsupported_switch` 随实现删除。
- [x] **C10 自定义 `__device__` 函数调用 → 已完成（M5.4）**：路线选「发射独立设备函数」而非内联展开。
      `build_kernel` 拆成 `declare_routine` + `define_routine_body`，新增 `emit_all_routines` 分三遍
      （先声明全部设备函数 → 再填 body → 最后建内核），以支持前向/相互调用。
      PTX 产出 `.func` + `call.uni`（callseq 走 `.param` 空间）。`stmt_return` 同步支持返回值。
      真机 e2e 已验证调用链与指针参数传参。`make check` **168/168**。
- [ ] **C11 表达力补遗（非阻塞）**：`__device__` 函数内联优化（目前 `-O0` 下每次真 `call`，
      NVPTX 的 call ABI 有寄存器保存开销，热路径可能需要 `alwaysinline`）；
      ~~`stmk_range_based_for`~~ **已随 C35 S-4 落地（2026-11-14）**；`stmk_asm` 仍未覆盖；
      `stmk_coroutine` 判 **Non-Goal**（与 [coolruntime/docs/TODO.md](../../coolruntime/docs/TODO.md) §D 的「设备端 C++ 协程」一致，
      不排期 —— 挂成待办会让清单虚胖，且与对端 Non-Goals 自相矛盾）。
      - ~~「递归的设备函数会生成 PTX 但 `ptxas` 会拒绝，可在前端提前报错」~~
        → **前提不成立，已实测推翻**：递归能正常跑（PTX 是真 `.func` + `call.uni`，
        sm_89 的硬件调用栈可执行），浅递归结果正确。**不做前端拦截** —— 递归合法，
        拦掉等于禁掉有效用法，而且静态也判不准运行期深度。
      - 真正的限制是**深度**：默认 per-thread 调用栈 1 KiB → 约 30 层（实测 n=30 对、
        n=50 起失败），超出后**结果保持初值**（R2 补错误码后实测返回 `700` IllegalAddress，
        早先记的 999 是 `Unknown`）。详见 [known-issues KI-4](known-issues.md)；回归用例
        `tests/golden/e2e/recursion.cu`。
        **✅ 2026-11-14：已有正面解法** —— coolrt 封装了 `coolDeviceSetLimit(coolLimitStackSize, n)`，
        用例里调到 64 KiB 后 n=50 算对（已做成该用例的第 2 步）。**新测的深度表**：
        默认 1 KiB 过 30 层、不过 50 层；64 KiB 过 2000 层、不过 5000 层（约 30 层/KiB）。
        **注意 sticky error**：一次溢出之后同进程内后续 launch 全失败，调大栈必须在
        第一次溢出**之前**，`recursion.cu` 把 100000 那档放在最后是刻意的。
        **踩过的坑**：C27 接入 -O2 后，原用例的 `n + rec(n-1)` 被 LLVM 闭式化成
        `n(n+1)/2`，**数值全绿但根本没在测递归**（把栈设回 1 KiB 也照样通过）；
        现已改为每层读全局内存，并加形态断言 `golden_device_il_to_ptx_recursion_call`
        锁住 `call.uni`。
      **已完成（C11 前半）**：`&&` / `||`（含短路）与指针复合赋值 `p += i` / `p -= i`，
      见 CHANGELOG 与 `tests/golden/e2e/logical_ptr.cu`。
      **剩余**：内联优化、`stmk_asm`。（`stmk_range_based_for` 已随 C35 S-4 落地；
      `stmk_coroutine` 判 Non-Goal，不再挂在待办里。）
      ~~coolrt 封装 `coolDeviceSetLimit` 以便调大调用栈~~ —— ✅ **已完成**（2026-11-14）。
- [x] **C12 MMA（Tensor Core）—— A1/A2/A4/A5 全部完成，ADR 0008 已批准**：方案见工作区根下
      `agent_space/mma-support-plan.md`（**不在仓库内、不提交**）；A0 spike 已通过
      （sm_89 上 `wmma.mma.sync` 可编可汇编）。
      **已完成（A1 + A2）**：coolrt 提供 4 个 fragment 类型（各 32 字节、对齐 4）与
      5 条**出参 ABI** 内建声明（`cool_wmma_load_a_row/_b_col/_c_row`、`cool_wmma_mma`、
      `cool_wmma_store_d_row`）；hacc 的 `try_translate_wmma_call` 映射到
      `llvm.nvvm.wmma.m16n16k16.*`，PTX 产出 5 条 `wmma.*` 指令、`ptxas` 汇编通过。
      三处关键取舍：① **出参 ABI**（不引入 `insertvalue` 通道，复用聚合 call/store +
      常量下标 extractvalue）；② **intrinsic 类型写死**（fragment 与 intrinsic **不同型**，
      只是 32 字节布局兼容，靠 opaque pointer 打通）；③ **fragment 用 u32/float 占位，
      而非 `unsigned short[16]`**（后者对齐 2，hacc 不读 `aligned` 属性 → 真机上未定义行为）。
      **A4 已完成（真机数值验证）**：`tests/golden/e2e/wmma_e2e.cu` 单 warp（1 block × 32 线程）
      跑 `D = A×B + C`（A row-major / B col-major、f32 累加），与 CPU 参考逐元素比对。
      矩阵元素只用 2 的幂（f16 精确 → 无舍入），容差收到 1e-6 相对，实测 `worst abs diff = 0`。
      **并做了反向验证**：把 A/B 传反（强制转换绕过 C 层类型检查）→ 192/256 不匹配、
      worst diff 30 → 变红。因为 mma 的 24 个实参同型、传错顺序编得过，「e2e 绿」不构成证据，
      必须先证明它能红。`make check` **205/205**、零 SKIP。
      踩坑：`.cu` 里 `<math.h>` 会被 EDG `--g++` 解析到 libstdc++ 的 wrapper（转发 `<cmath>`）→
      `c++config.h` → 21 个 `__has_builtin` 报错；与已知的 `<cstdio>` 同类，改用自写 `abs_d`。
      **A2.5 + A5 已完成（文档收口）**：三条红线（warp 一致 / 32B 对齐 / 顺序固定）已登记为
      **KI-3**（`docs/known-issues.md`，含「为什么没修」与修复优先级）；
      **ADR 0008（Tensor Core 子集）** 已写入 `docs/adr/0008-tensor-core-subset.md`，
      **Status = Accepted（2026-10 批准）**。
      **剩余**：~~仅可选的诊断增强（KI-3：对齐检查优先，warp-uniform 次之）~~
      → ✅ **红线 ②（对齐）已于 2026-11-14 落地**：`check_wmma_data_alignment` +
      `pointer_alignment`（「可证明才报错」，常量偏移走 `gcd(基址对齐, 偏移字节数)`）。
      用例 `diag_wmma_misaligned.cu`（位置 + 文案双档）与 `wmma_align_ok.cu`（三种合法写法
      不许误报）；两次反向验证：关掉检查 → 负向红、正向绿；把「证不出来」当错位 →
      正向**与既有 `wmma.cu` 同时红**。make check **331 → 335**、零 SKIP。
      **仍剩**：红线 ①（warp-uniform，需控制流分析）与 ③（fragment 传反，C 层已挡一部分）。
      **C4 已落地**（见 C4 条目）：`gpu_state` 探针把「无设备」与「初始化失败」分开，
      「初始化失败」现在返回 1 而非 77 —— A4 的数值防线不会再被静默 SKIP 掉：
      A/B 传反与 fragment 内部错位都编得过、只有数值错，数值断言是唯一防线。
      本轮实测到一个具体例证（2026-10-24，`nvidia_uvm` 未加载 → 宿主机 `modprobe` 前后各测一次）：
      - uvm 缺失时（`lsmod` 无 `nvidia_uvm`、`/dev/nvidia-uvm` 不存在、`/proc/devices` 无 510）：
        **coolrt 的 unit 测试是硬 FAIL**（`coolMalloc` 返回非 0），不是 SKIP —— 它没有 77 逃生口；
        而 **hacc 的 GPU e2e 是 SKIP(77) → ctest 显绿**（即 [dev-environment.md §1](dev-environment.md) 的假绿场景）。
      - 宿主机 `modprobe nvidia_uvm` 后（`/dev/nvidia-uvm` 于 22:02 出现、`cuInit` = 0、设备数 1）：
        两仓真机全绿（hacc 203/203、coolrt 15/15）。
      → C4 要分开的是**两件事**：hacc 侧「无设备 SKIP」必须与「初始化失败」区分，否则假绿；
        coolrt 侧硬 FAIL 本身安全，但错误信息应指向 uvm（现在只报 malloc 失败，指向错方向）。
- [ ] **S2 进阶子集（可选）—— 已立项；T1 / T3 / T4 已完成，T2 未开工**（计划见 [s2-plan.md](s2-plan.md)）：
      ADR 0004 的 S2 三块**成本差异极大**，已按实测拆分排期（砍掉 T2 约 3–5 天，含 T2 约 5–9 天）：
      - **T1 模板 `__device__` 函数**：✅ **已完成**。三条实测结论（与原判断不同）：
        ① 前提是 `coolfe++` 加 `--instantiate=used`——**不加时实例也只有声明、没有 body**
        （原先「EDG 已完成实例化、实例已是普通函数」的判断只比了签名，没看 `function_def_number`）；
        ② 模板原型靠 `is_template_function && is_prototype_instantiation` 识别（单用前者会
        误伤实例），同时覆盖签名被指针藏住的模板 kernel 原型；③ device 函数按 LLVM 签名唯一化
        （`twice__float_float` / `twice__i32_i32`），kernel 名不动。模板 kernel 原型已从
        「静默产出空 `.entry`」改为提示 + 跳过。详见 [s2-plan.md](s2-plan.md) §T1。
      - **T3 数学内建**：✅ **已完成**——16 个 f32 内建各自映射到**单条 PTX 指令**
        （`sqrt.rn` / `abs` / `min` / `max` / `cvt.rmi·rpi·rzi` / `fma.rn` / `rcp.rn` /
        `rsqrt.approx` / `div.approx` / `ex2·lg2·sin·cos.approx`）；精确档用 `==`、近似档容差 1e-4。
        **有意偏离原计划**：`sinf` **不**映射成 `sin.approx` —— 精确档 `sinf` / `cosf` / `expf` /
        `logf` / `powf` 一律不收录并明确报错（libdevice 属独立工作量），只收录「名字本身就是
        approx」的 `__expf` 等，避免静默降精度。详见 [s2-plan.md](s2-plan.md) §T3。
      - **T4 `__launch_bounds__`**：✅ **已完成**——实测原先**直接编不过**（不是静默忽略：
        coolfe++ 把 `void __launch_bounds__(256, 4) k(...)` 当成 `void` 变量声明）。已在 coolrt
        `device_builtins.h` 补两端可见空宏；hacc 侧用例 `tests/golden/e2e/launch_bounds.cu`
        （单参 / 双参 + 真机校验，含反向验证）。**不映射**到 PTX（`-O0` 下无实际收益）。
      - **T2 模板 kernel**（建议缓/砍）：实测改写器认不出 `kt<float><<<...>>>`
        （报「`<<<` 前未找到内核名」），且**未 launch 不产生实例** → 需改写器 + 桩注册 +
        名字 mangling 三处联动，成本是 T1 的数倍。
      - **开工前必须 spike**：EDG 判定「模板原型」的**可靠标志**。不能用签名嗅探——
        `__global__ void kt(T*)` 的指针把 `T` 藏住了，签名看起来完全正常。

- [x] **C13 CCN / 函数长度债务（`whitelizard.txt`）——已清零**：豁免清单由 **10 个函数 / 4 个文件**
      降为 **0 条**；门限不变（CCN ≤ 10、函数长度 ≤ 200 行，见 `Makefile` 的
      `CCN_THRESHOLD` / `FUNC_LENGTH_THRESHOLD`），`make ccn` 不再依赖任何豁免。全部为
      **行为等价**重构，前后 `make check` 均 **242/242**、零 SKIP。逐个处置：

      | 函数 | CCN 前 → 后 | 手法 |
      | --- | --- | --- |
      | `device::translate_operation` | 21 → 3 | 类别 → 处理函数查表（原 12 路 `switch` 的 case 就吃满预算） |
      | `host::rewrite_source` | 53 → 5 | 主循环 + 规则分派，每条规则一个返回 `RewriteStep` 的函数 |
      | `host::rewrite_launch` | 13 → 8 | 配置段解析抽成 `parse_launch_config` |
      | `driver::parse_args` | 13 → 9 | 抽 `take_stop_flag` / `is_keep_flag` / `take_inline_value_option` |
      | `device::classify_operator` | 12 → 3 | 谓词函数 + 优先级表（表序即优先级） |
      | 前端 `main` | 12 → 6 | 按阶段拆 `emit_host_source` / `invoke_frontend` / `report_il_output` |
      | `host::split_top_level` | 11 → 7 | 抽 `is_open_bracket` / `is_close_bracket` |
      | `device::map_type` | 11 → 4 | kind → 映射函数查表（聚合三 kind 共用 `map_struct_type`） |
      | `device::emit_pointer_arith` | 9（**早已达标**） | 只删清单行 |
      | `device::emit_ptx_from_il` | 4（**早已达标**） | 只删清单行 |

      **反向验证**：同一组 lizard 参数喂一份 CCN 12 的临时文件，退出码 1 —— 确认空清单没有
      把门禁放哑。
      ~~`whitelizard.txt` 保留（`make ccn` 的 `-W` 指向它）~~ → **2026-10-31 已删除该文件**：
      清单既已为空、`make ccn` 也不再传 `-W`，「豁免」这条路彻底关掉（超标只能改代码）。
      删除时重做了反向验证（喂 CCN 12 探针 → `make ccn` 报 Error 1 → 删探针 → 绿），
      确认拿掉 `-W` 后门禁没有变哑。
      （来源：原 `agent_space/m5-handoff.md` §5 的「CCN 债务」项，此前只在工作区文档里记，未落到本清单。）

- [x] **C14 设备内建第二批（P6 R5 第一批）**：`__popc` / `__clz` / `__ffs` / `__brev` /
      `clock()` / `clock64()` 已映射到 PTX（`try_translate_int_call`）。边界值
      `__clz(0)=32`、`__ffs(0)=0`、`__ffs` 1-based 在 `tests/golden/e2e/int_builtins.cu`
      逐个断言（**反向验证**：去掉 0 特判后 e2e 报 `0x21`＝33）。
      **`__ldg` 未做**：需先 spike（PTX 侧 `ld.global.nc` 的生成方式 + 按类型重载）。
      **踩坑**：e2e 操作数若全为字面量，LLVM 会常量折叠掉 intrinsic，PTX 里没有指令 →
      golden 断言空转；改为走主机传入的 seed。

- [x] **C15 `__ldg`（P6 R5 第二批，已实现）** —— spike → 实现的完整链路：

      **LLVM / PTX 侧**（llc 19.1.7 + ptxas sm_89 实测）：
      - 单加 `!invariant.load` **不够**：generic 指针上仍是 `ld.f32`；
      - **`addrspace(1)`（global）+ `!invariant.load` 两条件同时满足**才生成
        `ld.global.nc.f32` / `.u32` / `.v4.f32`；
      - 从 generic `addrspacecast` 过去也成立；带 GEP 偏移同样成立；ptxas 汇编通过。

      **IL / 前端侧**：`__ldg` 声明**不带 `__device__`**（与 `__syncthreads` 一致）；
      带 `__device__` 会撞 KI-5。load 类型可用 `map_type(expr->type)` 直接取，
      **不需要**重载分派机制。

      **反向验证（最有价值的产出）**：删掉 `setMetadata` 后 PTX 退回 `ld.global.f32`，
      但 e2e **数值断言全部通过** —— 「没走只读缓存」的假实现只有 PTX 形态断言能抓。
      （去掉 `addrspacecast` 则测不出差别：hacc 指针参数本已带 global 语义，
      该 cast 是 no-op。）

      **遗留**：向量重载（`float4` / `int4` 等）**已随 C17 完成**。

- [x] **C17 表达力缺口第一批（`bar.red` / `__ldg` 向量 / 取整两档）** —— 三件套齐备，
      `make check` **252/252**（242 → 252，+10 个 test）。与 coolrt 同轮提交。

      **① `__syncthreads_count/_and/_or` → `bar.red.{popc,and,or}`**：
      全仓**唯一**一处内联汇编（`llvm::InlineAsm`）。原因是 LLVM 19 没有
      `llvm.nvvm.bar.red.*` intrinsic —— spike 实测（`build/spike_bar_red/barred.ll`）
      声明后 llc 只当普通外部函数，PTX 出 `.extern .func` + `call.uni`，ptxas 阶段
      因未定义符号失败。
      **踩坑（价值最高）**：`bar.red` 是**三个**操作数 `d, a, c`，中间 `a` 是参与
      线程数（`0` = 取块大小）。只写两个操作数时 PTX 文本看着完全正常、llc 不报错、
      golden 的 `grep bar.red` 也照样通过，**只有 ptxas / 真机才暴露**
      （`Arguments mismatch`）。正确形态是拿 `nvcc -ptx` 生成同一语义的 PTX 对照
      出来的 —— 这类「grep 级形态断言看不见的错误」值得记住。
      **反向验证**：把 `and`/`or` 的 asm 互换 → 数值红在 `and(tid==0)` / `or(tid==0)`
      两条，形态仍绿（说明两档断言各管一件事）。

      **② `__ldg` 向量重载**：hacc 侧**零改动**（load 宽度取 `expr->type`），只加
      coolrt 声明 + 用例；golden 追加 `ld.global.nc.v4`。删 `!invariant.load` 的反向
      验证在新向量路径上复现了 C15 的结论：**数值全绿、仅形态红**。
      **顺带发现**：`out4[i].x = ...`（成员左值）不支持，已作为 C16 表新增一行。

      **③ `roundf` / `rintf` / `fmaf`**：**原判断是错的**，必须留档 ——
      coolrt TODO A.2 原写「`roundf`（`cvt.rni.f32`）」，但 spike 实测 NVPTX 把
      `llvm.rint`/`llvm.nearbyint` 都降到 `cvt.rni`，即 `.rni` 是 **rint 语义
      （.5 到偶数）**，而 CUDA `roundf` 是 **.5 远离零**。照原判断实现，
      `roundf(2.5)` 返回 2 而非 3，且能编、能跑、自测全绿。改用 `llvm.round.f32`
      （软件序列，约 8 条指令）。用例 `round_fma.cu` 的输入**全取 .5 边界**，
      让 round / rint / trunc 三者两两可分；`fmaf` 用
      `fmaf(1+2^-23, 1-2^-23, -1) = -2^-46` 区分「真 fma」与「先乘后加」。
      反向验证：把 `roundf` 改映射成 `llvm.rint.f32` → 数值 + 形态**双红**，
      报错点正是 0.5 / 2.5 / -0.5 / -2.5。

      三者共同的一条教训：**「一条 PTX 指令 + 一个 e2e」这种直觉估算，在这三个
      例子上全都错**（bar.red 无 intrinsic、roundf 无单条指令、__ldg 向量零改动）。
      开工前的 spike 不是形式主义。

- [x] **C18 成员左值（`v.x = ...` / `out4[i].x = ...` / `p->f = ...`）** ——
      `make check` **254/254**（252 → 254，+2 个 test）。纯表达式层改动，
      coolrt 侧**零改动**（无新声明、无 ABI 变化）。

      **做法（关键，值得记住）**：没有为「成员左值」写第二套实现，而是把
      「成员访问」统一成**成员地址**：
      - `try_translate_member_address()` 算成员指针，基可以是变量、下标
        （`out4[i]`）、解引用（`*p`）或嵌套成员，递归复用 `translate_expr_address`；
      - 右值 = 成员地址 + `load`；左值 = 直接把成员地址交给
        `translate_assign` / 复合赋值 / 取址，**这些通路一行没改**。

      **向量为什么能共用这套**：`float4` 映射成 `<4 x float>`，而 **LLVM 允许对
      向量类型做 GEP**（`gep <4 x float>, ptr %p, i64 0, i64 2`）。spike 实测
      （`build/spike_bar_red/gepvec.ll` + llc）直接落成 `st.f32 [%rd1+8]` ——
      即「GEP 第二下标取元素地址」与 struct 的 `CreateStructGEP` 等价，
      不需要 load/insertelement 的读-改-写。**原以为要写两套，实测一套就够。**

      **踩坑**：`p->f` 不是 `eok_dot_field`，是 **`eok_points_to_field`**（基是
      *指针值*而非对象地址），且成员索引要在 **pointee** 的 field_list 里查。
      把它并进 `is_dot_field_operator` 一类（差别只在基怎么求）比另写 handler 省一半代码。

      **反向验证（两次，都选真正破坏语义的注入）**：
      1. 向量成员 GEP 的**两个下标写反**（`{zero, idx}` → `{idx, zero}`）→
         `ldg` 数值红在「分量错位」（`v[0].c1 = 0, want 0.5`），而 **PTX 形态断言
         毫无反应** —— 印证「取错偏移」这类错误只有数值能抓；
      2. 箭头基退化成「取地址」（`translate_expr` → `translate_expr_address`）→
         `struct_member` 精确红在 `p->f` / `p->i` 两条，局部成员断言仍绿（分层正确）。

      **用例**：`ldg.cu` 向量段改为成员左值写法（下标基写入 / 变量基写入 /
      成员复合赋值三条通路），新增 `struct_member.cu`（混合字段结构体 +
      `p->f` 箭头 + `s.f += 1`）。后者**只做数值断言**，理由写在文件头：
      该功能的失效模式是算错偏移，PTX 形态上看不出来（上面反向验证 ① 已证实）。

- [x] **C19 warp 原语第一批（`__shfl_down_sync` / `__ballot_sync`）** ——
      `make check` **259/259**（254 → 259，+5 个 test）。coolrt 声明 + hacc 映射 + e2e/golden
      三件套同轮完成。

      **范围：九条全部完成（9/9）**。落地顺序是「先 2 条验通分派机制、再铺其余 7 条」——
      先验证「按实参类型选 intrinsic」这条路（S1 说工作量就在这层），批量铺开才安全；
      事实证明这个顺序是对的：铺开时又踩到一个 down 与 up 语义不同的问题（见下）。
      声明按 `i32` / `f32` 两档重载，`double` / `long long` **不声明**（LLVM 19 没有
      64 位 shfl intrinsic，CUDA 是拆两个 b32；不声明则 C 层直接「找不到重载」，
      不会静默错值）。

      **本轮唯一的实质坑（必记，踩了两次）：`shfl.sync.*.b32` 的第 4 个操作数 `c` 是
      clamp，而且各模式的取值方向不同 —— `.down` / `.idx` / `.bfly` 用**段上界 31**，
      `.up` 用**段下界 0**。** ① 最初把 down 按「宽度 32」传：位域溢出、段退化成一个
      lane，每个 lane 都拿回自己的值（`sum = v × 2^5`）；② 铺开时把 up 沿用 down 的 31，
      up 同样退化成「返回自身」。**两次的 PTX 形态都完全正常**，只有数值断言能抓 ——
      这是「数值 + 形态」双档必须并存的最强实证（本项目已有 __ldg、本次两例）。

      **第二个坑：测试期望不能想当然。** 第一版按「Σ_{k=lane..31}」算逐 lane 期望，
      实测 lane1 期望 527 / 实际 320 —— **实现是对的、期望是错的**：`.down` 归约树里
      只有 lane0 累到完整和，其它 lane 得到的是「按 delta 位模式可达」的子集。
      最终做法是 host 侧**模拟同一棵归约树**（`simulate_down()`）来生成逐 lane 期望，
      只把 `lane0 == 528` 作为可手算的硬断言（也就是 plan 的验收口径）。

      **第三个坑（CMake 层）**：形态断言的 `grep -q 'a\\.b\\.c'` 在 CMake 字符串里
      反斜杠层数极易数错，多一层就变成「匹配字面反斜杠」而**静默失配**。
      改用 `grep -qF`（固定字符串）后不再需要转义。

      **反向验证**：把 `shfl.sync.down` 注入成 `.up` → e2e 数值与形态断言**双双变红**
      （`e2e_hacc_warp_shfl_run` + `..._instr`），回滚后全绿。

      **反向验证（两次）**：① 把 `.down` 注入成 `.up` → 数值与形态**双双变红**；
      ② 把 `any` / `all` 的 intrinsic 互换 → 数值精准红在 `check_extended`
      （`any = 0, want 1`）。第二条能红是有前提的：用例特意让 any 与 all 用**同一个
      谓词**（`v > 16`，结果必然一个 1 一个 0）—— 最初写的 `any(v>16)` / `all(v>0)`
      恰好都是 1，互换根本抓不到（已修正，见用例注释）。

      **未做（刻意）**：`width` 子段参数未支持（声明只收 3 个实参，传第 4 个会编不过）；
      `double` / `long long` 不提供重载。九条内建本身无遗留。

- [x] **C20 诊断质量：混淆「特性未支持」与「变量未声明」** —— `make check` **261/261**
      （259 → 261，+2 个 test）。纯 hacc 侧，coolrt 零改动。

      **问题**：`extern __shared__ int s[];` 之前报的是
      `<file>:11: 引用了未声明的变量（M1.2.3 仅支持参数与函数内局部变量）` ——
      行号指向内核体**使用处**、文案指向「变量名拼错」，与真实成因（动态共享内存尚未支持）
      无关。对一个自称「诊断面向教学」的项目，误导性提示比编不过本身更糟。

      **根因比预想的深一层**：file-scope `__shared__` 本来就有专条诊断（「__shared__ 变量
      不能声明在文件作用域」），但它**只查 variable 的 attributes**。实测这种写法的
      `cool_shared` 属性挂在 **数组 element_type 的 typeref 包装**上：
      `variable.type → tk_array(int []) → element_type → tk_typeref(for_type_attributes)
      → int`，于是漏判 → 继续往下翻译 → 最终在内核体落到兜底文案。
      修法是**沿类型链往下找属性**（`type_has_shared_attribute`，限深 4 层），
      再新增 `is_dynamic_shared_var`（`__shared__` + `number_of_elements == 0`）单独出诊断：
      指向**声明行**、说明「尚未支持」、给出替代写法与落地计划位置。

      **另一个坑在测试自身**：文案断言最初写「输出含『动态共享内存』」，而我写的兜底文案里
      也提了这四个字 → 退回旧行为时该断言**照样绿**。是反向验证把它撞出来的：改成断言
      「请改用静态长度」（只出现在专指诊断里）+ 不得出现「不可见的变量」，才真正有区分力。
      **教训：正向关键词断言要先证明它能红。**

      **反向验证**：把属性查找退回「只看 variable」→ 位置断言与文案断言**双双变红**，
      回滚后全绿。

      **顺带改进兜底文案**：从「引用了未声明的变量（仅支持参数与函数内局部变量）」改为
      枚举当前真实支持的变量类别（参数 / 函数内局部变量 / 文件作用域 `__device__`·`__constant__`），
      并点明动态共享内存与普通全局变量尚未支持。

      **后续（C21）**：动态共享内存已支持，本条的「请改用静态长度」专指诊断与两个
      `diag_dynamic_shared*` 用例已随之下线；但「`cool_shared` 属性可能挂在数组
      element_type 的 typeref 包装上」这条实测结论仍然有效，C21 直接复用了它。

- [x] **C21 动态共享内存（`extern __shared__ T s[]`）** —— `make check` **264/264**
      （261 → 264：删掉 C20 的两个诊断用例，换成 e2e + golden 共 5 个）。纯 hacc 侧，
      coolrt 零改动（`coolLaunchKernel` 本来就有 `sharedMem` 参数）。

      **实现**：file-scope 的 `extern __shared__ T s[]` 发射成 `addrspace(3)` 的**外部**
      全局、类型 `[0 x T]`；它和静态 `__shared__` 共用同一张「变量 → 地址」表（seed 进
      `kc.locals`），所以下标翻译一行没改。

      **两处必须改的判断**：
      1. `translate_array_to_pointer` 对不完整数组**直接返回地址** —— 首元素地址就是数组
         起始地址；而 `map_type` 按设计会拒绝 `n == 0`（会报「不支持不完整数组类型」）。
      2. file-scope 检查里「动态共享内存」必须**先于**「静态 `__shared__` 不许放文件作用域」
         判断，否则这个合法写法会被当成非法。

      **一个被实测推翻的直觉（重要，别照直觉下结论）**：原以为「IR 里用 `[1 x T]` 而不是
      `[0 x T]` 会把共享内存大小锁死、导致越界静默错值」。反向验证证明**不会**：把 0 改成 1
      之后 PTX 变成 `.b8 s_dyn[4]`，但 e2e 的 n=64 / n=128 **仍然全绿** —— 因为 `.extern`
      本身已经表达「大小由启动参数定」，方括号只是声明文本。
      → 用 `[0 x T]` 的理由是「让意图在 PTX 里可见」，**形态断言是这条意图的唯一防线**，
      它不是数值防线的替代品。该订正同步写进了代码注释与 CMake 注释。

      **用例**：`dynamic_shared.cu` 把同一份 kernel 用两种 `sharedMem`（n=64 / n=128）各跑
      一次、逐元素验证逆序结果 —— 这才证明长度是**运行期**决定的，而非编译期写死。
      **反向验证**：`[0 x T]` 注入成 `[1 x T]` → 形态断言（要求 `s_dyn[]`）变红，数值仍绿。

      **未做**：`sharedMem` 传得比实际需要小属未定义行为（驱动不检查、越界不报错，与 CUDA
      一致），不做运行期检查；`__cvta_generic_to_shared` 也未提供（R7 的另一半）。

- [x] **C22 设备端断言落地 + `printf` 可行性否决** —— `make check` **269/269**（264 → 269，+5）。
      跨仓：coolrt 加声明，hacc 加映射。

      **先说 printf：在现有架构下做不了，建议记入 Non-Goal。**
      「printf 是个外部符号」这件事在 GPU 上不成立。实测（材料在 `build/spike_printf/`）：
      - LLVM 19 的 NVVM intrinsic 表里**没有** printf / vprintf / assert；
      - 它们在 PTX 里只是 `.extern .func` + `call.uni`（不报错、也不特判）；
      - 用 Driver API 直接加载这种 PTX：`cuModuleLoadData` **成功**、kernel **确实执行**
        （用标记值 777 验证过，排除「没跑」）、sync 无错，但 **vprintf 返回 0 且 stdout
        无任何输出** —— 即它是**静默空桩**（CUDA 的 printf 依赖 device runtime，
        驱动 JIT 只给符号占位）；
      - 先 `cuCtxSetLimit(PRINTF_FIFO_SIZE, 1MB)`（配置成功、读回 1048576）再调用，
        **仍然无输出** → 不是 FIFO 没开。
      → 要支持 printf 只能**自研输出通道**（设备写环形缓冲 + host 读回并格式化），
      等于重造一套运行时，与本项目「不做 nvcc 复刻」的定位不符。

      **assert 可做，改走 PTX `trap`**：`cool_assert(expr)` 失败即 `trap; exit;`，
      host 侧 `coolDeviceSynchronize` 返回 **719**（`CUDA_ERROR_LAUNCH_FAILURE`，正是
      coolrt P6 R2 补的 `coolErrorLaunchFailure`）。代价是**拿不到断言消息文本**，
      但保证「失败即报错、不静默错值」——这正是本项目最看重的那条线。

      **两个实现细节**：
      1. 宏**不能用三目运算符**：`((expr) ? (void)0 : f())` 会撞 hacc 子集的
         「不支持的运算符」，改用 `do { if (!(expr)) { __cool_assert_fail(); } } while (0)`。
      2. 断言失败后 context 进入**粘性错误**状态、后续操作全废（与 CUDA 一致），
         用例里把失败段放在最后。

      **反向验证**：把映射从 `llvm.trap` 换成 `llvm.nvvm.barrier0`（模拟「假保险丝」）→
      e2e 打印「断言失败却报成功 —— 静默错值，最坏情况」**变红**；形态断言（要求 PTX 含
      `trap;` 且不得出现 `__assertfail`）同时变红。双档都能抓。

- [x] **C23 向量构造 `make_*` + 向量类型补全** —— `make check` **274/274**（269 → 274，+5）。
      跨仓：coolrt 加 8 条 `make_*` 声明与 8 个向量类型，hacc 加 `try_translate_make_call`。

      **实现**：`make_*` 是**聚合值返回**，用 `insertelement`/`insertvalue` 直接构造，
      不是函数调用（PTX 里不该出现 `make_*` 符号 —— 这是形态断言的判据）。
      S3 spike 关于「IL 保留 struct 返回值」的结论在这里兑现：不需要 wmma 那种出参 ABI。

      **两个坑**：
      1. **`isAggregateType()` 对 LLVM 向量返回 false**。M3.0 的类型映射里 2/4 分量是
         `<N x T>` 向量、3 分量才是 `{T,T,T}` struct，所以判据不能只认 aggregate ——
         第一版就这么写，直接误报「返回类型不是聚合类型」。现在按 `isVectorTy()` /
         `isStructTy()` 分两种落地。
      2. 该函数一开始 CCN 13 被门禁拦下，把「按类型填聚合」抽成 `build_aggregate`
         才降到门限内（**门禁在起作用，别绕过**）。

      **新发现的语言子集缺口（已记入 C16）**：`const float3 v = make_float3(...)`
      **编不过**，报「不支持的运算符（M1.2.3 仅覆盖算术/比较/赋值/取址/解引用/转换）」——
      去掉 `const` 就正常。标量 const（如 `const float base = ...`）没问题，**只有聚合/向量
      类型 + const** 触发。这条错误信息很误导（用户会以为是自己表达式写错），
      与 C20 是同一类问题。用例暂时规避（用非 const）。

      **用例**：`make_vectors.cu` 覆盖 8 个构造函数 × 逐分量断言（分量值互不相同，
      **顺序写反必然被抓**），外加 `sizeof` 断言锁住「3 分量无 padding」的 CUDA 语义。
      **反向验证**：把落位的值反转（索引不变）→ 数值断言**红**、形态断言**仍绿** ——
      正好印证「字段顺序错了也编得过，只有数值能抓」。

- [x] **C24 `const` 聚合局部变量（`const float3 v = ...`）** —— `make check` **274/274**
      （测试数不变：修复体现在 `make_vectors.cu` **恢复 `const` 写法**，它因此成为回归）。
      纯 hacc 侧，coolrt 零改动。

      **根因不是类型映射，而是 EDG 多插了一个运算符**。把两版 IL 的地址规范化后对比
      （`plain` vs `const`，材料在 `build/spike_constagg/`），唯一差异是：
      `eok_class_rvalue_adjust` **多出 1 个** —— 即 C++ 的「类右值调整」。
      它对 POD、无基类的类型是**恒等变换**，hacc 没处理 → 落到「不支持的运算符」。

      **修法**：右值路径（`translate_operation`）与左值路径（`translate_expr_address`）
      各加一条恒等透传（转操作数）。

      **诊断教训（与 C20 同一类）**：报的是「不支持的运算符（仅覆盖算术/比较/赋值/…）」，
      信息完全指向表达式，真实成因却是 `const` 这个**限定符** —— 用户几乎不可能
      从中猜到自己该去掉 `const`。

      **反向验证**：移除右值特判 → `const` 版**精确复现原错误**、非 const 版仍正常；
      恢复后全绿。

      **排查手法值得复用**：两个 `.cu` 只差一个 `const`，各自 `--emit-il-text` 后
      **把 `@<addr>` 规范化再 diff**（直接 diff 会因为地址不同产生上万行噪声），
      再按 `operation.kind` 做计数差 —— 一步就定位到具体是哪个 `eok_`。

- [x] **C25 诊断文案：说出具体是哪个运算符** —— `make check` **275/275**（274 → 275，+1 diag）。

      **动机**：C20 / C22 / C24 三次都栽在同一类坑上 —— 报「不支持的运算符」+ 一份笼统
      清单，用户无法判断是**自己写法越界**还是**编译器没收录**，只能靠猜；
      而真实成因往往是限定符、隐式转换这类跟「运算符」无关的东西。

      **改法**：EDG 自带 `db_operator_names[]`（`il_def.h`），直接查表拿人类可读名，
      **不用自己维护上百项映射表**，也不会随 EDG 升级漂移。再把空格换成下划线，
      得到 IL 里的 `eok_xxx` 写法，用户可以立刻拿去 grep `--emit-il-text` 的输出。

      效果：
      - 符号类 → `不支持的运算符 "?"；子集尚未收录（可能是写法超出 M1.2.3…）`
      - 命名类 → `不支持的运算符 "class rvalue adjust"（IL 中记作 eok_class_rvalue_adjust）；…`

      **一个坑**：符号类运算符**没有**对应的 `eok_` 标识符形状（真实标识符是
      `eok_conditional` 之类，与符号名无机械对应），硬拼会得到 `eok_?` 这种误导内容。
      现在只对「字母开头」的名字生成 IL 名，符号类省略该段。

      用例 `diag_operator_named`：正则要求运算符名**带引号**出现，一旦退化回笼统文案立刻红。
      反向验证：把文案改回旧版 → 测试红；恢复 → 绿。

- [x] **C26 f32 SGEMM 探路（为 coblas/codnn 摸上限）** —— `make check` **280/280**（275 → 280，+5）。

      目的不是「实现 GEMM 库」，而是**用真实负载量出脚手架的实际上限**，
      顺便把语言子集的边界撞出来。结论：**能跑、数值正确，但只有峰值算力的 ~5%**。

      **实测（RTX 4060 Laptop，f32 峰值约 15 TFLOPS；N=1024，20 次迭代取均值）**：

      | 版本 | 时间 | 吞吐 | 峰值占比 |
      | --- | --- | --- | --- |
      | 朴素（每线程 1 输出，无 shared） | 4.30 ms | 499 GFLOPS | 3.3% |
      | tiled TILE=16 | 3.05 ms | 704 GFLOPS | 4.7% |
      | tiled TILE=32 | 2.58 ms | 831 GFLOPS | **5.4%** |

      TILE=16 只比朴素快 1.4 倍，TILE=32 才到 1.7 倍 —— 远低于经典 tiling 的预期
      （3–8 倍）。原因不是 tiling 写错（数值全对），而是**三处结构性缺失**：

      1. **没有 `#pragma unroll`**（全仓无 unroll 支持）→ 内层 K 循环不展开；
      2. **没有寄存器分块** → 每线程只算 1 个输出，计算访存比上不去；
      3. 没有 vectorized load / double buffering（`cp.async`）。

      这三项不做，TILE 再调也就 5% 上下。**cuBLAS 在同类卡上能到 60–80%**，
      差距约 10 倍 —— 这就是「能算」和「能用」的分界。

      **撞出来的三个语言子集缺口**（都已在用例里绕过并注释原因）：
      1. **`++k`（前置自增）不支持** —— 报「不支持的运算符 "pre ++"」。
         *这条是 C25 诊断改动的第一次实战回报*：一眼看出是 `pre ++`，没走弯路。
      2. **`__shared__` 的二维数组下标生成错误 GEP**
         —— `getelementptr [16 x float], [16 x float] %v, i64 0, i64 0`，
         base 不是指针，LLVM verifier 直接拒绝。**这是 hacc 的真 bug**（非子集限制），
         目前只能一维化绕开；修它需要看多维数组下标的地址计算。
      3. **设备端不能 include `<time.h>` / `<stdlib.h>`** —— EDG 编系统 C++ 头会报
         （`c++config.h` 5 处、`time.h` 1 处）。计时改用 coolrt event，host 数组用 static。

      **用例**：`tests/golden/e2e/sgemm.cu`（N=256 全量校验，双重交叉 ——
      CPU 参考 + 两个 GPU 版本互证）。**性能只打印不断言**（GFLOPS 机器相关，写进断言会 flaky）。
      形态断言要求 PTX 里真有 `.shared` 与 `bar.sync`。
      **反向验证**：删掉 `__syncthreads()` → 数值红**且**形态红（两档都抓到）；恢复后全绿。

      **对 coblas/codnn 的直接含义**：f32 路线现在可以开工，但预期上限就是峰值的几个百分点；
      要真正可用，优先级是 `#pragma unroll` > 寄存器分块 > `half` 类型 > `cp.async`。

- [x] **C27 接入 LLVM 优化 pipeline（O2），端到端默认开启** —— `make check` **281/281**（280 → 281，+1）。

      **根因比「缺 `#pragma unroll`」更深一层**：`emit_ptx` 里 `parse_ir_module` 之后
      直接 `addPassesToEmitFile`，**从来不做任何 IR 优化** —— 等价 `-O0`。
      所以循环不展开只是表象，LICM / instcombine / GVN / mem2reg 全都没跑。
      这也是 C26 里 SGEMM 只有峰值 5% 的主因。

      **收益（SGEMM，RTX 4060 Laptop，N=1024）**：

      | 版本 | O0 | O2 |
      | --- | --- | --- |
      | naive | 499 GFLOPS | 906 GFLOPS |
      | tiled TILE=32 | 831 GFLOPS | **~900–1080**（多次测量有波动） |

      **关键设计：分档，而不是一刀切开优化。**

      一开 O2，**13 条 golden 形态断言立刻变红**（`bitwise_and`、`compound_or`、
      `logical_ptr_shortcircuit` 等），而**数值 e2e 全过**。原因是优化把
      `and`/`or`/`xor` 这类常量折叠掉了 —— 形态断言本来就依赖「翻译层原样出产物」。

      所以：

      - **`coolicc` 默认 `-O0`**（golden 形态测试直接调它，验证翻译层）
      - **`hacc` 端到端固定传 `-O2`**（`run_device_stage`），拿性能
      - `coolicc` 新增 `-O0..-O3` 参数，为将来留手

      **两个坑**：
      1. **第一次改到了死代码上**。`build_coolicc_args()` 只有定义、**从未被调用**
         （真正路径在 `run_device_stage` 里内联拼参数）。改完跑起来毫无异常、
         只是性能没变 —— 靠 `diff` 中间产物（hacc 产物 == O0 产物）才发现。
         死代码已删除，避免下次再踩。
      2. **`ctest DEPENDS` 只保证顺序、不重跑依赖**。第一版把「生成 hacc 产物」和
         「比较」拆成两个 test 用 DEPENDS 串，反向验证时**不变红**（比的是上次遗留文件）。
         改成自包含脚本 `tests/scripts/check_opt_level_applied.sh`（自己生成两份产物）
         才有效。**这是一条通用教训**：涉及产物比较的断言必须自包含。

      **用例**：`e2e_hacc_opt_level_applied` —— 同一 `.cu` 分别走 hacc（-O2）与
      coolicc（-O0），两份 PTX 必须不同。反向验证：去掉 `-O2` → **红**；恢复 → 绿。

- [x] **C28 SGEMM 寄存器分块 + FMA 融合** —— `make check` **286/286**（281 → 286，+5）。

      在 C27 的 O2 基础上，把「每线程 1 个输出」改成 **TM×TN = 4×4 个累加器**。
      这是纯库代码手法，不需要编译器新特性 —— 靠 O2 把内层小循环展开、把 `acc[]`
      提升到寄存器。**这一步才把 SGEMM 从「玩具」拉到「能用」的边缘。**

      **实测（RTX 4060 Laptop，f32 峰值约 15 TFLOPS，N=1024）**：

      | 配置 | GFLOPS | 峰值占比 | 备注 |
      | --- | --- | --- | --- |
      | naive（O2） | 762 | 5% | 对照 |
      | reg 64/4/4 | 3119 | 21% | 本文件 |
      | reg 128/8/8 | 2832 | 19% | 累加器太多，spill |
      | reg 128/4/8 | ~~5050~~ | — | **假数据，见下** |
      | reg 64/4/4 **+ FMA** | **3226** | **21.5%** | 最终 |

      从 C26 的 5.4% 一路到 21.5%，**4 倍**。

      **三个坑（都栽过）**：

      1. **配置必须自洽**：`blockDim.y * TM == BM`、`blockDim.x * TN == BN`。
         试 `BM=128/TM=4` 时报出 **5050 GFLOPS** —— 因为 `ty*TM` 最大只到 63，
         **少算了 3/4 的行**，时间虚短。破坏这条不会报错、只会「变快」。
      2. **性能数字必须有正确的正确性校验兜底**。第一次测 naive 时复用了 reg 的 grid
         （每 block 64×64），naive 只算了左上 1/16，却因 `check` 只看左上 32×32 而**假绿**，
         报出 **11.4 TFLOPS**（峰值的 75%）这种不可能的数值。
         修法：**加分散采样点**（四个角 + 中心 + 1/3 处），不只查左上角。
      3. 上面两个坑都是靠「至少有一个校验覆盖到错误区域」抓到的 —— 校验窗口本身
         不能和被校验的分块边界重合。

      **FMA 融合（顺手修的编译器问题）**：查 PTX 发现 SGEMM 里是
      19 条 `mul.rn.f32` + 19 条 `add.rn.f32`、**一条 FMA 都没有**。
      原因是 `emit_fp_arith` 生成的 `fmul`/`fadd` 没带 `contract` fast-math flag，
      LLVM 不会自行融合。加上后 PTX 变成 19 条 `fma.rn.f32`、mul/add 归零。
      CUDA 默认 `-fmad=true`，这里对齐它。

      **但性能只涨 3.4%（3119 → 3226）** —— 这个数字比改动本身更有信息量：
      **瓶颈已经从 ALU 转到数据供给**（shared memory 带宽 / 全局访存延迟）。
      继续堆 ALU 侧的优化没有意义，下一步该做 double buffering 或减少 shared 访问。

      **用例**：`tests/golden/e2e/sgemm_reg.cu`（N=256，数值 + 分散采样；
      性能只打印不断言）。形态断言要求 `.shared` + `bar.sync`。

      **已知盲区**：这类**性能**优化退化（比如把 TM/TN 改回 1）后，数值与形态断言
      都仍然通过 —— 只能靠人工 benchmark 发现。已在此处记录，避免误以为它有回归保护。

- [x] **C29 FP16 标量：`__half` + 转换内建** —— `make check` **291/291**（286 → 291，+5）。

      为 coblas/codnn 的 FP16 路线打地基。**关键决策是类型的承载方式**：

      `__half` 用 **`struct { unsigned short x; }`**，而不是 `typedef unsigned short __half`。
      理由：后者会让 `h1 + h2` **静默变成整数加法** —— 编译通过、结果全错，
      这种坑比「编不过」危险得多。包成 struct 后，任何未显式转换的算术都会编译失败。
      代价是转换要做一次 struct ↔ 位模式的拆装，可以接受。

      **实现（spike 先行，材料 `build/spike_half/`）**：
      - `__float2half` → `fptrunc float→half` → `bitcast half→i16` → `insertvalue`
      - `__half2float` → `extractvalue` → `bitcast i16→half` → `fpext half→float`
      - llc 把 `fptrunc`/`fpext` **直接**映射成 `cvt.rn.f16.f32` / `cvt.f32.f16`，
        **不需要任何 NVVM intrinsic**（`f16.ll` 三行就验证完了）
      - 形态断言锁这两条指令

      **顺带修掉 `eok_lvalue_adjust`**：`const __half h = ...` 的后续使用会触发它 ——
      和 C24 修的 `eok_class_rvalue_adjust` 是**姊妹运算符**（都是 EDG 在 cv 限定符
      位置插的包装层）。两者都归到 `is_identity_adjust()` 恒等透传。
      *这已经是这个坑的第二次出现，说明「cv 限定符相关的 eok_ 都是恒等」是一个
      可以预先假设的规律，不必等撞上再查。*

      **测试补强（差点漏掉）**：最初的断言只查「精确值往返相等」+「相对误差有上界」——
      但若实现退化成**什么都不做**（原样返回 f32），误差恒为 0，**照样全绿**。
      补了一条「近似值必须真的变了」（f16 尾数 11 位，`0.1` 不可能原样回来），
      实测 `truncated 6/8`（另 2 个是 0.0 与 f16 最大值，本就可精确表示）。
      **反向验证**：把 `fptrunc` 换成直接截位 → 数值全红；恢复 → 绿。

      **尚未提供**：f16 算术（加乘）、`__half2` 打包运算。需要时先转 float 算。
      这两项要做 FP16 GEMM 的**计算**部分才需要；而 Tensor Core 路径（wmma）
      只要求数据是 f16 位布局，现在已能满足。

- [x] **C30 FP16 矩阵乘：`__half` + wmma 全链路** —— `make check` **296/296**（291 → 296，+5）。

      验证「设备端 `__float2half` → shared → `cool_wmma_load_*` → m16n16k16 mma
      （f16×f16→f32）→ f32 输出」整条链路。**实测 worst diff = 0**（输入只用
      2 的幂 / 简单值，f16 内精确、f32 累加无舍入）。

      之前的 `wmma_e2e.cu` 用 `unsigned short` 位模式表造数据，那是在没有 `__half`
      时的权宜；这个用例走真实写法。

      **过程中撞出 3 个问题，修了 1 个**：

      1. **`__shared__` 不能声明在文件作用域** —— hacc 明确报错，诊断清楚（不是坑）。
      2. **【已修】指针 cast 落到了 `CreateIntCast`**：把 `__shared__` 数组传给
         `const void*` 形参时，生成 `sext ptr addrspace(3) to ptr` 这种**非法 IR**。
         `emit_scalar_cast` 此前只区分「浮点/非浮点」，指针被当成整数。
         修法：抽出 `emit_int_or_ptr_cast`，指针走 `CreatePointerCast`
         （跨地址空间自动变 `addrspacecast`）。
         **这是 shared 数据进 wmma 的必经之路，不修就只能全走全局内存。**
      3. **【未修，已记录】`__attribute__((aligned(32)))` 在 `__shared__` 上不生效**。
         实测 PTX 是 `.shared .align 8`，而 wmma 的 load/store 要求 **32 字节**。
         试过 `v->type->alignment`，但那是**元素的自然对齐**（`__half` 得 2），
         aligned 属性并没有落到 `a_type::alignment` 上 —— 设上去反而从 8 降到 2，
         已回滚。
         目前**靠 shared 段基址 + 各数组大小恰为 32 的倍数**达成，改布局就可能失配，
         而且只表现为数值错（与 KI-3 同类）。**要修得先搞清 aligned 属性在 IL 里的落点。**

      **用例**：`tests/golden/e2e/wmma_half.cu`（单 tile 16×16×16，全量比对）。
      形态断言要求 `cvt.rn.f16.f32` + `wmma.mma.sync.aligned.row.col.m16n16k16.f32.f32`
      + `wmma.load.a.sync.aligned.row.m16n16k16.f16` + `.shared` 同时出现。
      *写断言时照抄实测 PTX 指令名* —— 凭印象写成 `mma.sync...` 会漏（这次就漏了一次）。

- [x] **C31 修 `__shared__` 的 `aligned(N)` 不生效**（C30 遗留的正确性问题）——
      `make check` **296/296**（测试数不变，wmma_half 的形态断言加了一条）。

      **根因**：`__attribute__((aligned(N)))` 落在 **`a_variable::alignment`** 上
      （IL 里明确写着 `alignment: 32`），**不是** `a_type::alignment`。
      后者是**元素的自然对齐**（float 得 4、`__half` 得 2）——
      C30 时我用了 type 的那个，结果把 `.shared .align 8` 降到 2，比不改还糟。

      **教训**：这次先 dump IL 看字段落在哪，再改代码；上一次是直接猜字段、
      猜错了还让指标变差。**先看 IL 再动手**，成本低得多。

      **修法**：`gv->setAlignment(max(v->alignment, 8))`。

      > **订正（L7，2026-11-14）**：上面这句「LLVM 对 shared 全局的默认就是 8」
      > **是错的 —— 默认是 4**。于是 `max(…, 8)` 把裸 float 数组从 4 抬到了 8，
      > 让 LLVM 生成更慢的指令序列，sgemm 1024³ 从 **3226 掉到 2578 GFLOPS（-17%）**，
      > 而全部数值断言**一条没红**。正确修法是「只在 N > 4 时才显式设」。
      > 详见下面的 L7 条。**教训：文档里凭印象写下的数字，会被后续代码直接继承。**

      **效果**：wmma_half 的四个 shared 数组从 `.align 8` 变成 **`.align 32`**，
      终于不再依赖「数组大小恰为 32 的倍数」这个巧合。

      **形态断言**加了 `grep -qF '.shared .align 32'`。反向验证：
      把 setAlignment 去掉 → **红**；恢复 → 绿。

      **又踩了一次 C27 的坑**：第一次反向验证只跑 `-R 'wmma_half_instr'` 单条，
      **没变红** —— 因为 ctest 的 DEPENDS 不重跑上游的「生成 ptx」那一步，
      比的是上一次遗留的 .ptx。**跑整组 `-R 'wmma_half'` 才有效。**
      *这条已经记过一次（C27），还是又犯了 —— 凡「断言上一步产物」的测试，
      验证时必须连同生成步骤一起跑。*

- [x] **L7 修 shared 默认对齐被抬到 8 造成的 17% 性能回归**（C31 引入）——
      `make check` **303/303**（302 → 303，+1 形态断言）。

      **症状**：`build/spike_reg/sgemm_reg.cu` 这份源码，用 22:12 编的旧二进制跑
      **3118 GFLOPS**，用当前 hacc 重编同一份源码只有 **2578**，数值全对。

      **七个嫌疑全部排除**：全零输入被显存压缩（填 `0x3f` 不变）/ `alpha`·`beta`
      分支 / 迭代次数与降频 / store 向量化 / 寄存器溢出（两边 `ld.local` 都是 0）/
      输入数据分布（改成 spike 的公式仍低）/ host 侧开销（量级只占 2–3%）。

      *方法论纠正*：早期拿「两个 kernel 的 fma 指令总数」对比
      （`with_ab`+`no_ab` vs `sgemm_reg`+`sgemm_naive`），**根本不可比**，白看一轮。

      **定位**：把新旧两个 exe 里内嵌的 PTX 抠出来逐行 diff，第一处实质差异是

      ```text
      旧：.shared .align 4 .b8 __shared_As[2048];
      新：.shared .align 8 .b8 __shared_As[2048];
      ```

      **根因**：C31 的 `max(v->alignment, 8)`。当时 TODO 写「LLVM 对 shared 全局的
      默认就是 8」——**这个前提是错的，默认是 4**。裸 `__shared__ float` 的
      `alignment` 就是 4，取 max 后被抬到 8。数组起点（2048 的倍数）与 bank 布局
      都没变，所以数值 100% 正确；但 LLVM 在 align 8 下生成了**更慢的指令序列**。

      **修法**：`if (want_align > 4) gv->setAlignment(...)` —— 只有真声明了更大对齐
      才动，其余一个字不改。wmma 的 `aligned(32)` 是 32 > 4，照样生效。

      **效果**：sgemm 1024³ **2578 → 3225 GFLOPS**，与 C28 记录的 3226 吻合。

      > **关于测量口径（coblas 侧后来发现，补记于此）**：上面 2578 / 3225
      > 都是**冷态**数字 —— 当时的 bench 只做 3 次 warmup 就计时，而 GPU 从
      > 低功耗爬到满频要几十毫秒。coblas 把基准改成「预热 300ms + 3 轮取最小」
      > 之后，同一份 1024³ 的热态数字是 **3948**。
      > 这不影响本条结论：修复的因果是**同条件前后对比**（同为冷态），
      > 不依赖绝对值。但**以后再做性能对比，必须在预热后的状态下做** ——
      > 否则 22% 的冷启动差距会把真实效果淹掉，或者反过来伪造出效果。

      **形态断言** `golden_device_il_to_ptx_sgemm_reg_shared_align`：
      `.shared .align 4` **必须命中**，且 `.shared .align 8` **必须不命中**。
      反向验证：注入回 `max(N,8)` → **精确只有这一条红**（其余 5 条 sgemm_reg
      测试仍绿）；恢复 → 全绿。

      **为什么非加不可**：这是「数值 100% 正确、性能 -17%」的回归，
      AGENTS.md ① 讲的正是这种情形。没有形态断言，下次同样改错仍然全绿。

      **教训**：
      1. **benchmark 有 ~5% 噪声**。早期用两组各 2 次测量就断言「不是波动」，
         结论下早了。本次靠的是**同一源码、新旧二进制的 A/B**，不是跨时间比数字。
      2. **文档里的错误前提会被代码继承**。C31 是照着 TODO 里那句错的「默认 8」
         写的，改代码前没人去核。

- [x] **C32 FP16 GEMM：多 tile + K 循环累加** —— `make check` **301/301**（296 → 301，+5）。

      每 block = 1 warp 算一个 16×16 tile，grid = (N/16, M/16)，K 按 16 步循环累加。
      **正确性：256³ 的 65536 个元素 worst diff = 0**。

      **写法上唯一需要注意的点**：四个 fragment 结构体名不同是**刻意的**
      （编译期抓 A/B/C/D 传反），所以**不能 `fc = fd`**（类型不同）。
      累加用指针 cast 做 in-place：`cool_wmma_mma(&fd, &fa, &fb, (cool_wmma_frag_c*)&fd)`。

      ## 关键结论：FP16 朴素实现比 f32 优化实现**还慢**

      | 实现 | GFLOPS | 说明 |
      | --- | --- | --- |
      | f32 寄存器分块（C28） | **3226** | 21.5% of f32 峰值 |
      | FP16 wmma 朴素（本项） | **1427** | ~2.4% of FP16 峰值（约 60 TFLOPS） |

      **Tensor Core 的算力完全没有兑现。** 原因全是结构性的，不是接错指令：

      1. **每 block 只有 1 个 warp** —— 一个 SM 能跑几十个 warp，这里 occupancy 极低，
         延迟完全藏不住；
      2. **K 每步两次 `__syncthreads()`** —— 同步开销占满，而 warp 太少没有别的活可切；
      3. **没有 double buffering** —— 载入完才能算，算完才能载入下一批；
      4. **每步都从全局重新读 A/B** —— 没有跨 warp 的数据复用。

      **这条比「wmma 能用」重要得多**：拿到 mma 指令 ≠ 拿到 mma 性能。
      cuBLAS 的 FP16 GEMM 在同类卡能到 60–80% 峰值，差距在**工程**（多 warp 协作的
      block tiling、pipeline、共享内存复用），不在指令。

      对 coblas/codnn 的含义：**FP16 路线的下一步不是新编译器特性，而是把 C28 那套
      寄存器分块经验搬到 wmma 上** —— 用 4–8 个 warp 共享一个 64×64 的 block tile。

      **用例**：`tests/golden/e2e/gemm_f16.cu`（64³，正确性；性能只打印不断言）。
      形态断言要求 `wmma.mma...` + `.shared .align 32` + `cvt.rn.f16.f32` 同时出现。

- [x] **C33 FP16 GEMM：修 B 的 coalescing（+60%）** —— `make check` **301/301**（测试数不变）。

      **只改了 4 行**（线程映射），1024³ 从 **2021 → 3228 GFLOPS**。

      | 尺寸 | 改前 | 改后 | 提升 |
      | --- | --- | --- | --- |
      | 256³ | 1427 | 1655 | +16% |
      | 512³ | 1910 | 2933 | +54% |
      | 1024³ | 2021 | **3228** | **+60%** |

      改后正好追平 f32 寄存器分块版（3226）—— 而这是**两种完全不同的算法**
      （CUDA core 手写 vs Tensor Core），撞到同一个吞吐，说明瓶颈在同一个地方。

      **问题**：B 的 tile 载入写成
      `j = idx / TILE; kk = idx % TILE` —— 线程递增时 `kk` 先变，
      全局地址 `b[(k0+kk)*N + ...]` 每步跳 **N 个元素**，32 个 lane 各占一个
      sector，每 32 字节只用 2~4 字节。
      **改法**：换成 `kk = idx / TILE; j = idx % TILE`，让 lane 之间地址连续，
      写 shared 时再转置（`sb[j*TILE + kk]`）。代价是 shared 写跨步，值得。

      **尺寸越大收益越大** —— 256³ 只 +16%（全在缓存里），1024³ 才 +60%。
      这与 arXiv `2608.10103` 的结论一致：*大矩阵下性能跟着内存系统行为走
      （global-load coalescing、DRAM active cycles），而不是 Tensor Core 利用率*；
      它的 Table XII 用同一个「转置读」变体测到 **3.1×** 差距。

      **同时修正 C32 的判断**：当时写「每 block 只有 1 个 warp，occupancy 极低」
      并据此建议「堆 warp」。那篇论文的实测是「**occupancy 是吞吐的糟糕预测指标**」
      —— 它的 `int8_wmma` occupancy 最高却一直被反超。真正的问题是**访存模式**。

- [x] **C34 `--emit=module`：给库生成可链接的设备映像** —— `make check` **302/302**（301 → 302，+1）。

      解决 `agent_space/coblas-hacc-gaps.md` 的**缺口 1（阻塞级）**：hacc 没有可链接目标，
      导致 `coblas` 这类库无法静态持有内核，只能退化成「运行时读 `.ptx` 文件」。

      **根因**（比「没提供 obj 输出」更具体）：桩的内核名单来自**源码改写器的
      `<<<>>>` 启动点扫描**（`launch_rewrite.cpp` 的 `step_launch`）。纯 kernel 库
      既没有启动调用、也没有 `main`，于是 `kernel_names` 为空 →
      `generate_stubs` 返回空串 → 拿不到任何 PTX 载体。

      **修法**：新增 `--emit=module`，内核名单改从 **PTX 的 `.visible .entry`** 解析
      （设备侧真值，与源码里有没有调用点无关），生成自包含的 `.cpp`：

      ```cpp
      namespace hacc_module_<stem> {
          static const unsigned char kImage[] = { 0x2f, ... };
          const unsigned char* image(size_t* size);
          const char* const* kernel_names(size_t* count);
      }
      ```

      **自带两个约束**：只 `#include <stddef.h>`（不依赖 hacc 任何头，库能直接编）；
      命名空间按 stem 派生（一个库链多个 `.cu` 不冲突）。

      **端到端验证**（用 coblas 的真实内核，不是玩具）：
      `kernels/sgemm.cu` → `--emit=module` → 独立 `g++ -c`（`-Wall -Wextra -Werror` 通过）
      → 链接 `libcoolrt` → `coolModuleLoadData` 加载 → `coolLaunchKernel` 启动 →
      **`C[0] = 384.0`（A=2, B=3, K=64，期望 384）**。

      **用例** `e2e_module_emit`：一个脚本跑完「生成 → 形态断言 → 独立编译 → 真机执行」。
      形态断言含**自包含性检查**（生成物不得出现 `#include <hacc...>`）。
      **反向验证**：把 `parse_entry_names` 换成返回空（模拟旧行为）→ **红**；恢复 → 绿。

      **顺带**：新增的两个函数首次就把 CCN 顶到 11（门限 10），拆出
      `scan_ident_end` 与 `dispatch_terminal_mode` 后回到门限内；测试的 `main` 也从
      14 拆成 `validate_metadata` + `run_and_verify`。**门禁又在起作用。**

      **对 coblas 的影响**：可以把「运行时读 .ptx」换成「PTX 内嵌进库」，
      部署从「`.so` + `.ptx`」变成单个 `.so`。切换本身是 coblas 侧的活。

- [x] **C35 C 语言子集缺口（语法级）—— ✅ 已清零（2026-11-14，S-1/S-2/S-3/S-5/S-4 全部落地）**：
      **与 C16 分开记账**：C16 记的是「设备内建」，本条记的是**普通 C/C++ 语法**。
      这几条此前只散落在 C25 / C26 的正文里，从未进过待办，于是「单一真相」漏掉了
      **最高频的用户可见缺口**。实测材料在 `build/spike_gaps/`（不入库）。

      | # | 缺口 | 实测报错（hacc `bdb2fac`，2026-11-14） | 修法提示 | 优先级 |
      | --- | --- | --- | --- | --- |
      | **S-1** | ~~**二维数组下标**~~ ✅ **已完成（2026-11-14）** | 原报 `error: base of getelementptr must be a pointer`（IR `getelementptr [4 x float], [4 x float] %4`），**是真 bug**。根因两处：base 按 rvalue 取（数组被 load 成值）→ 改为按类型分叉（数组取地址、指针取值）；部分下标结果仍是数组 → 按 C 语义退化成首元素地址。用例 `array_2d.cu`（共享/局部二维 + `row = A[1]` + `*(A[2]+1)`）；形态断言 `..._array_2d_shared`；反向验证：索引注入常量 0 → 数值 8 条 + 形态双红 | 已落地（**coblas 的一维化绕法可以撤了**） |
      | **S-2** | ~~**三目运算符 `?:`**~~ ✅ **已完成（2026-11-14）** | 原报 `不支持的运算符 "?"`（IL 记作 `eok_question`，operands 三节点链）。已翻成 `br` + `phi`（**保短路**，不是 `select`）；用例 `ternary.cu` + 形态断言 `..._ternary_selp`；反向验证：改成 select 后 `短路失效 then=1 else=1` | 已落地 |
      | **S-3** | ~~**前置 `++k` / `--k`**~~ ✅ **已完成（2026-11-14）** | 实测**后置也不支持**：四个节点 `eok_pre_incr/_pre_decr/_post_incr/_post_decr`。已落地（前置=新值、后置=旧值、地址只求值一次、指针按元素步进）；用例 `incrdecr.cu` + 形态断言 `..._incrdecr_arith`；反向验证：改成「永远返回新值」→ `int[0] got=8 want=7`、`a[j++]=5` 写到 a[1] | 已落地 |
      | **S-5** | ~~**指针相减**（`p - q`）~~ ✅ **已完成（2026-11-14）** | 原报 `不支持的运算符 "pd"`。**枚举名纠错**：IL 里是 **`eok_pdiff`**（il_def.h: "Pointer difference … returns an integer (ptrdiff_t)"），`pd` 只是 `db_operator_names[]` 的可读名 —— 按它拼成 `eok_pd` 是错的，本行原记法已订正。用例 `ptr_diff.cu`（正/负方向、`float*` 缩放、64 位结果、指针比较）；形态断言 `..._ptr_diff_scaled` 要求 `sub.s64` + `shr.u64`；反向验证：除数乘 2 → 数值 5 条红、比较 2 条仍绿 | 已落地 |
      | **S-4** | ~~**range-based `for`**~~ ✅ **已完成（2026-11-14）** | 原估算「一个 handler + `kStmtTable` 一行」**实测不成立**，见下方说明。用例 `range_for.cu`（局部数组 / `__shared__` 数组 / 浮点 / 迭代次数 / 迭代变量每轮更新）；形态断言 `..._range_for_shared` 要求 `ld.shared.u32` + `__shared_sh+4`；反向验证：把迭代变量提到循环外 → 数值 4 条 + 形态 1 条**双档红** | 已落地 |

      **为什么 S-1 排第一**：它让**最标准的 kernel 写法**直接编不过，而错误信息完全指向
      LLVM 内部（用户看不懂）；coblas 的 sgemm/hgemm 至今只能「一维化 + 手算下标」绕开
      （见 `tests/golden/e2e/sgemm.cu` 与 `coblas/src/kernels/` 的注释）。
      **S-2 / S-3 成本都很小**（各半天量级），但覆盖几乎所有边界处理与循环代码。

      **验收口径（照项目惯例）**：每条都要 e2e（数值）+ 形态断言（PTX 指令 / IR 形状），
      并做反向验证。S-1 的形态断言要能区分「不报错」与「真算对」——它当前的表现是
      **编译期就炸**，所以修好后必须有一条二维访问数值正确的用例。
      S-2 必须专测**短路**：`cond ? f() : g()` 里未被选中的分支不得产生副作用。

      **S-5 实现要点**（`OpClass::PtrDiff` + `emit_pointer_diff`，纯 hacc 侧、coolrt 零改动）：
      - 换算 `(ptrtoint p - ptrtoint q) / sizeof(*p)`，即 GEP 的逆运算。除数**不手算
        sizeof**：用 `&((T*)null)[1]` 的 ptrtoint（GEP 常量表达式），由后端按 DataLayout
        折叠 —— 手算要自己处理聚合/向量/对齐，容易算错。
      - **实测确认 EDG 不会预先把差值缩放**：若它已经除过，`float*` 那组会算出 0 而不是 n。
      - 用例特意加了 **64 位那组**：`out[]` 是 int，结果存之前已截断到 32 位，而 `-O2`
        把 i32 的 `sdiv` 折成**裸 `shr.u64`**（负数靠截断才碰巧对）。存进 `long long`
        才真正要求除法的符号语义，实测 i64 版本另有符号偏置修正。
      - 顺带回归指针比较（`p > q` / `p == q`）：icmp 对指针本就合法，此前没人测过。

      **S-4 实测形态与「成本很小」的估算不符（重要，别照旧估算排期）**：
      EDG 确实把 range-for 降成了 `__range/__begin/__end` + `begin != end` + `++begin`
      （il_def.h 有完整叙述），但**这四个变量都没有对应的 `stmk_decl` / `stmk_init`**，
      只有变量自己挂的 `init_kind=initk_dynamic` + `dynamic-init`。因此后端必须自己物化
      四处初始化。另外两个新事实：
      1. `__range` 的类型是 **`int (&)[N]`**，初始化是 `eok_reference_to`；`__begin`
         的初始化里还有 `eok_ref_indirect`。**a_type 里引用就是 `tk_pointer`**
         （il_def.h: "Also used for references in C++"），所以不需要新的类型映射。
      2. 这两个 `eok_` **只对 `compiler_generated` 节点放行**（`require_generated_reference`）：
         用户手写的 `int& r = x;` 仍然 fail loud —— **语言子集（ADR 0004）一个字没变**。
      - 踩坑：隐藏变量**没有 `source_corresp.name`**，把空指针交给 `CreateAlloca` 的 Twine
        会**直接段错误**（`coolicc` 无任何诊断、退出码 139）。已改给占位名。
      - 迭代变量的槽位在循环外开一次（alloca 落循环体里会变成每轮一次动态栈调整），
        但**值必须每轮重取**（`v = *__begin`）—— 这正是反向验证注入的那一处。
      - `-O2` 会把定长 range-for **整个展开**（本用例三处循环全无 `bra`/`setp` 残留，
        与 C27 递归被闭式化成等差数列同源）。所以形态断言只能锁**访存形态**：
        `ld.shared.u32` + `__shared_sh+4`（元素步进 4 字节；按字节步进会是 `+1`），
        不能锁循环指令。**这条对后来者尤其重要：定长循环的形态断言必然空转。**

- [ ] **C16 表达力缺口盘点（本轮登记，未开工）**：与 coolrt 的 R4–R7 **成对推进**。
      **声明与主机侧的状态以 `coolruntime/docs/TODO.md` A 段 +
      [runtime-api-plan.md](../../coolruntime/docs/runtime-api-plan.md) 为准**，
      本清单只记 **hacc 侧要做的事**，不复制对端条目（复制必然漂移）。按「解锁哪类程序」排序：

      | 缺口 | hacc 侧要做 | 前置 | coolrt 对应 |
      | --- | --- | --- | --- |
      | **warp 原语**（`__shfl_*_sync` / `__ballot_sync` / `__any·all_sync` / `__syncwarp` / `__activemask`） | 新增 `try_translate_warp_call`，挂进 `kCallTranslators`；**难点是按实参类型选 intrinsic**（`i32`/`f32`/`b32` 变体），不在声明 | **✅ 9/9 已完成（C19）**：九条全部可用并真机验证（`shfl` 四种模式 + `vote` 三种 + `bar.warp.sync` + `activemask.b32`）。**S1 ✅** 真名表见下；`c` 操作数的 up/down 差异见 C19 | R4 / A.3 |
      | **动态共享内存** `extern __shared__ T s[]` | ✅ **已完成（C21）**：发射 `addrspace(3)` **外部**全局、类型 `[0 x T]`；与静态路径共用「变量 → 地址」表，下标翻译零改动。`translate_array_to_pointer` 对不完整数组直接返回地址（首元素地址即数组起始） | **S2 ✅** 已解除 | R7 |
      | `__syncthreads_count` / `_and` / `_or` | ✅ **已完成**：`bar.red.*` 一条指令。**两个坑**：① LLVM 19 无 `llvm.nvvm.bar.red.*` intrinsic（生成未定义 call）→ 改用 `llvm::InlineAsm`（全仓唯一一处）；② `bar.red` 是**三个**操作数 `d, a, c`（中间是参与线程数，`0` = 取块大小），少一个只在 ptxas 阶段报 `Arguments mismatch`。用例 `sync_red.cu` | 无 | R7 |
      | `__ldg` **向量重载**（`float4` / `int4` / `uint4`） | ✅ **已完成**：hacc 侧**零改动**（load 宽度由 `expr->type` 决定），只加声明 + 用例。golden 追加 `ld.global.nc.v4` | 无 | A.4 |
      | **成员左值** `v.x = ...` / `out4[i].x = ...` / `p->f = ...` | ✅ **已完成（C18）**：统一成「成员地址」——右值 = 地址 + load，左值 = 地址直交赋值通路。向量走 GEP 第二下标，与 struct 共用一套；`p->f` 是 `eok_points_to_field` 且须在 pointee 查成员 | 无 | — |
      | ~~`__byte_perm` / `__funnelshift_l`·`_r`~~ | ✅ **已完成（2026-11-14）**：`__byte_perm` → `llvm.nvvm.prmt` → 单条 `prmt.b32`；`__funnelshift_l/_r` → **内联汇编** `shf.{l,r}.wrap.b32`（`llvm.fshl/fshr.i32` 在 LLVM 19 NVPTX **不落单指令**，实测展开成 shl/shr/or 序列 —— 材料 `build/spike_c16/probe*.ptx`）。用例 `byte_perm_funnel.cu` + 形态断言（三条指令 + 不得有 `.extern .func`）；反向验证两次：`wrap`→`clamp` 注入 → 数值红在 shift=32/33 且形态红；`prmt` 的 x/y 交换 → 数值红、形态仍绿 | 已落地 |
      | `atomicInc` / `atomicDec` | ✅ **已完成（2026-11-26）**。**原判断需订正**：LLVM 19 的 `atomicrmw` **有** `uinc_wrap`/`udec_wrap`，语义与 CUDA 一致；但 NVPTX 后端无指令选择，实测落 `atom.global.cas.b32` 重试循环。故走 `llvm.nvvm.atomic.load.inc/dec.32` → 单条 `atom.global.{inc,dec}.u32`。用例 `atomic_incdec.cu`；形态断言锁「**无 cas** + 无 `.extern .func`」；反向验证两次（intrinsic 互换 → 数值红/形态绿；退回 atomicrmw → 数值绿/形态红） | 已落地 | A.1 |
      | **64 位 / double 原子**（`atomicAdd/Exch/CAS` 的 `ull`、`atomicMin/Max/And/Or/Xor` 的 `ll` 与 `ull`、`atomicAdd(double)`） | ✅ **已完成（2026-12-09）**。**hacc 侧零代码改动** —— 现有 `atomicrmw` 机制按「EDG 类型的符号性 + 元素位宽」分派，对 64 位天然可用；缺的只是 coolrt 的声明与验证。**探针结论（`build/spike_atomic64/`）**：`add/max/min/exch/and/or/xor/cas` 的 i64 全落**单条** `atom.global.{add.u64,max.s64·u64,min.s64·u64,exch.b64,and·or·xor.b64,cas.b64}`，`fadd double` → `atom.global.add.f64`（sm_60+），**没有 CAS 重试循环**（与 inc/dec 那次「语义能表达、形态不能」不同）。**两处口径**：① **没有 `atomicAdd(long long*)`** —— CUDA 也不提供，别按对称性补；② `ll`/`ull` 必须重载区分，判错符号是**静默错值**（`-1` 当无符号就是 `2^64-1`）。用例 `atomic64.cu`（四层：竞争 / **宽度 2^32** / **符号语义正反各一** / 旧值），形态断言同时要求 11 条指令存在且无 `.extern .func`；**反向验证**：把符号性强制成 false → 数值红（`got 0x0, want 0x8000…`）**且**形态红（`max.u64` 消失）；顺带把负向样本 `diag_atomic_type_unsupported.cu` 从 `double` 迁到 `short`（实现一个类型就会让拿它当样本的负向用例翻绿，C35 的老规矩） | 已落地 | A.1 |
| **`cp.async`**（`__pipeline_memcpy_async` / `__pipeline_commit` / `__pipeline_wait_prior`） | ✅ **已完成（2026-11-27）**：`llvm.nvvm.cp.async.{ca,cg}.shared.global.{4,8,16}` 落**单条** `cp.async` 指令；**但 `commit_group` / `wait_group` / `wait_all` 的 intrinsic 不落指令**（退化成 `.extern .func` + `call.uni`），故这两条走**内联汇编**（全仓第 3 处，前两处 bar.red / shf）。长度只认 4/8/16 且要编译期常量，否则 fail loud。用例 `cp_async.cu`；形态断言「三条指令都在 **且** 无 `.extern .func`」；反向验证两次：宽度恒为 `.4` → **数值红、形态绿**（证明双档互补）；不发 wait → **形态红 + 数值红**。ADR 0008 里 `cp.async` 原属 Tensor Core 子集 Non-Goal，此处按「coblas 需要 double buffering」单独立项，不影响 MMA 子集口径 | 已落地 | A.4 |
      | `make_float3` 等向量构造 + `char4`/`short2`/`longlong2` 等类型 | ✅ **已完成（C23）**：`make_*` 用 insertelement/insertvalue 直接构造聚合值（**不是函数调用**）；8 个类型已补进 coolrt 头 | **S3 ✅** 已兑现（值返回可翻译） | R5 / A.4 |
      | **`const` 聚合局部变量**（`const float3 v = ...`） | ✅ **已完成（C24）**：根因是 EDG 在成员访问上多插一个 `eok_class_rvalue_adjust`（恒等变换），左右值路径各加一条透传即可 | 无 | — |
      | 设备端 `__assertfail` | ✅ **已完成（C22，改用 `trap`）**：`cool_assert(expr)` 失败即 `trap; exit;`，host 侧 sync 拿到 719。**拿不到消息文本**，但失败即报错 | **S3 ✅** | R6 |
      | 设备端 `printf` | ❌ **否决（C22）**：`vprintf` 在纯 Driver API 加载 PTX 的路径下是**静默空桩**（返回 0、无输出，FIFO 也配过）。要做得自研输出通道 = 重造运行时 | — | R6 → **Non-Goal** |

      **建议起手顺序**（低成本高收益优先，不必按上表顺序）：
      1. ~~`__syncthreads_count/and/or` + `__ldg` 向量重载 + `roundf`~~ —— ✅ **已全部完成**
         （`make check` 242 → **252**）。三项的反向验证都已做，`roundf` 那一条同时
         修掉了 coolrt TODO 里「`roundf` = `cvt.rni`」的错误判断（`.rni` 是 rint 语义）。
      2. ~~**`成员左值`**~~ —— ✅ **已完成（C18）**，254/254。做法是把成员访问统一成
         「成员地址」，左值/右值共用一套（向量走 GEP 第二下标，不需要
         insertelement 读-改-写）；
      3. ~~`stmk_range_based_for`（见 C11）~~ —— ✅ **已完成（C35 S-4，2026-11-14）**。
         原估「一个 handler + 表里一行」**实测不成立**：`__range/__begin/__end` 没有对应语句，
         只有变量自己的 dynamic-init，后端得自己物化四处初始化（细节见 C35 S-4 条）；
      4. ~~三个 spike（S1/S2/S3，各自半天量级）~~ —— ✅ **已全部完成**（2026-11-14）。
         结论见下节，并已写回 [edg-il-reference.md](edg-il-reference.md) 与
         `coolruntime/docs/runtime-api-plan.md` §5。现在可以按结论给 R4 / R6 / R7
         与 `make_*` 正式排序了。
         （S1 顺带复现了「NVVM intrinsic 名先验后写」这条纪律：`llvm.nvvm.bar.red.*`
         不存在，`vote.*`/`activemask` 的**后缀也不是直觉那样**，见下节。）

      （登记依据：对两仓 TODO / plan 与 `il_to_llvm.cpp` 实际分派路径的盘点；
      另核实 `coolMallocPitch` / `coolMemcpy2D` / `coolDeviceSetLimit` / `coolModuleLoadDataEx`
      在 coolrt 头文件 **0 命中**，均未提供。）

### S1 / S2 / S3 spike 结论（2026-11-14 实测；材料在 `build/spike_*`，不入库）

**S1 · warp intrinsic 形态**（`build/spike_warp/`，手写 `.ll` + `llc-19 -march=nvptx64`）

| 目标 | LLVM 19 intrinsic 名 | 签名 | 落到的 PTX |
| --- | --- | --- | --- |
| `__shfl_sync` | `llvm.nvvm.shfl.sync.idx.{i32,f32}` | `(i32 mask, T, i32 srcLane, i32 width)` | `shfl.sync.idx.b32` |
| `__shfl_up_sync` | `llvm.nvvm.shfl.sync.up.…` | 同上 | `shfl.sync.up.b32` |
| `__shfl_down_sync` | `llvm.nvvm.shfl.sync.down.…` | 同上 | `shfl.sync.down.b32` |
| `__shfl_xor_sync` | `llvm.nvvm.shfl.sync.bfly.…`（**bfly，不是 xor**） | 同上 | `shfl.sync.bfly.b32` |
| `__ballot_sync` | `llvm.nvvm.vote.ballot.sync`（**无 `.b32` 后缀**） | `(i32 mask, i1) -> i32` | `vote.sync.ballot.b32` |
| `__any_sync` / `__all_sync` | `llvm.nvvm.vote.{any,all}.sync` | `(i32, i1) -> i1` | `vote.sync.{any,all}.pred` |
| `__syncwarp` | `llvm.nvvm.bar.warp.sync` | `(i32 mask) -> void` | `bar.warp.sync` |
| `__activemask` | `llvm.nvvm.activemask`（**无 `.b32`**） | `() -> i32` | `activemask.b32` |

三条实测结论：

1. **`mask` 是显式操作数**。按老式 3 参数签名（无 mask）声明会被 llc 直接拒
   （`Callsite was not defined with variable arguments`）。
2. **`vote.*` 与 `activemask` 的名字不带类型后缀**。按 `vote.ballot.sync.b32` 写，llc
   **不报错**，而是静默生成 `.extern .func` + `call.uni` 外部调用 —— 看着编过了，实际是未定义函数。
   **判据必须是「PTX 里没有 `.extern .func` / `call.uni`」，不是 grep 到 `vote` 字样**：
   第一版探针正是命中了声明里的函数名而误判为全绿。
3. **`i64`/`f64` 的 shuffle 在 LLVM 19 没有 intrinsic**（`shfl.sync.down.i64` 同样落成外部
   call）。CUDA 对 `long long`/`double` 的 `__shfl_*` 是**拆两个 b32** 实现的；hacc 若要做
   必须照拆，不能指望一条指令。

**S2 · `extern __shared__` 的 IL 形态**（`build/spike_s2s3/`，`coolfe++ --emit-il-text`）

`extern __shared__ int s_ext[];` 在 IL 里是一个 **file-scope variable**：

- `storage_class: sc_extern`；`type → tk_array`
- `incomplete: TRUE`、`number_of_elements: 0`（**「长度未知」就是这么表达的**）
- `element_type: int`、类型 `alignment: 4`
- 带 `cool_shared` 属性（`kind: unrecognized` / `family: gnu` / `syntactic_location: specifier`）

→ 与静态 `__shared__`（有 `number_of_elements`、非 `sc_extern`）**可判别**，hacc 能据此分叉
生成 `addrspace(3)` 的 extern 全局。**R7 的动态共享内存可做**，不是「可能整项不可做」。

**S3 · 可变参 + 聚合值返回**（同目录）

- **聚合值返回：可以**。`__device__ P2 mk_p2(float,float)` 的 routine `type` 是
  `P2 (float, float)`，`function_def_number: 2`、`defined: TRUE`；调用点 `eok_call` 节点自身
  `type` 就是 `P2`。**IL 没有把它降成「出参 ABI」** —— 所以 `make_float3` 这类值返回可行
  （wmma 走出参，是因为内建声明那样写，不是 IL 的限制）。
- **可变参：实参保留**。`printf` 的 routine `type` 是 `int (const char *, ...)`；`eok_call`
  的 `operands` 指向**被调用者**，实参挂在它的 `next` 链上，实测链为
  `printf → "n=%d\n" → n → NULL` —— **varargs 实参的个数与类型可静态取到**。
  → R6（printf / assert）**不因 IL 表达力而需要降级**；工作量在 hacc 侧发射
  `vprintf`/`%printf` 与 `coolDeviceSetLimit(PrintfFifoSize)` 的配套。

> 方法学留档：S1 的第一版探针**误判为全绿**（grep 命中的是 `.extern .func` 声明的函数名）。
> 这与 C15 的 `__ldg`「数值全绿、形态已错」是同一类陷阱 —— **spike 自己也要形态判据**，
> 不能只看「llc 退出码 0」。

**C16 补遗 · `cp.async` 的三条指令形态**（`build/spike_cpasync/`，手写 `.ll` + `llc-19`）

| 目标 | LLVM 19 的路径 | 落到的 PTX |
| --- | --- | --- |
| `__pipeline_memcpy_async`（4/8/16） | `llvm.nvvm.cp.async.{ca,cg}.shared.global.{4,8,16}`（**存在**） | 单条 `cp.async.ca.shared.global [dst], [src], N` |
| `__pipeline_commit` | `llvm.nvvm.cp.async.commit_group`（**存在**） | ❌ **不落指令** → `.extern .func` + `call.uni`，只能内联汇编 |
| `__pipeline_wait_prior` | `llvm.nvvm.cp.async.wait_group(i32)`（**存在**） | ❌ 同上 → 内联汇编 `cp.async.wait_group N` |

**这条最值得记**：`commit_group` / `wait_group` / `wait_all` 的 intrinsic **存在、能过 verifier、
llc 退出码 0**，但 PTX 里是**未定义外部调用**。只有 ptxas 才报，或者靠「PTX 里不得有
`.extern .func`」这条否定断言提前抓住。与 S1 的 `vote.*` 名字写错是同型陷阱 ——
**「intrinsic 存在」不等于「后端有指令选择」**。

**C16 补遗 · `prmt` / funnel shift 形态**（`build/spike_c16/`，手写 `.ll` + `llc-19` + `ptxas`）

| 目标 | LLVM 19 的路径 | 落到的 PTX |
| --- | --- | --- |
| `__byte_perm` | `llvm.nvvm.prmt(i32,i32,i32)`（**存在**，一一对应） | 单条 `prmt.b32` |
| `__funnelshift_l` | `llvm.fshl.i32` **不落单指令** —— 展开成 `and/shl/shr/not/or` 五六条 | ❌ 只能内联汇编 → `shf.l.wrap.b32` |
| `__funnelshift_r` | 同上（`llvm.fshr.i32`） | ❌ → `shf.r.wrap.b32` |

三条结论：

1. **`llvm.fshl/fshr` 不是「能用就行」**：它语义正确、也不产生外部调用，但 LLVM 19 的
   NVPTX 后端没接到 `shf.*` 上（`probe.ptx` 里是一串移位拼出来的）。TODO 表格里写的
   「`shf.l`/`shf.r`」只有走内联汇编才成立 —— 这是全仓**第二处**内联汇编（第一处 bar.red）。
2. **wrap vs clamp 必须查文档、不能凭印象**：`__funnelshift_l/_r` 是 `shift & 31`（wrap），
   `_lc`/`_rc` 才是 `min(shift,32)`（clamp）。依据是**本机 CUDA 头**
   `/usr/local/cuda/include/sm_32_intrinsics.h` 的原文注释（离线可查）。e2e 用
   shift ∈ {0,1,4,16,31,**32**,**33**} 把这条钉住：wrap 下 32/33 与 0/1 等价。
3. **形态判据仍要带「不得出现 `.extern .func`」**（S1 的教训）：intrinsic 名字写错时
   llc 只会静默生成外部调用。

---

## C'. 交付面（安装 / 分发）

- [x] **C36 可安装的编译器（`cmake --install` / `make install`）—— ✅ 已完成（2026-12-09）**
      **问题不是「没写文档」，是这些规则真的不存在**：改之前 `grep -n '^\s*install(' ` 在 hacc
      **零命中**（全工作区只有 coolruntime 有），于是三个可执行只能在构建树里用
      `<repo>/build/hacc`，下游 coblas 只能靠 `../hacc/build/hacc` 这种相对路径硬编码定位编译器
      —— 除了「三仓原地摆好、各自 `make build`」，任何其它使用方式都不成立。

      **做了什么**：
      - `install(TARGETS hacc coolfe++ coolicc …)` + `include/`（`coolcc/` 随编译器分发）
        + `lib64/cmake/hacc/{haccConfig,haccConfigVersion}.cmake`（`find_package(hacc CONFIG)`
        → `hacc::hacc` / `hacc::coolfe++` / `hacc::coolicc` 导入目标）；前缀默认
        `/usr/local/cool`、libdir 固定 `lib64`（与 coolruntime 一致）。
      - **两处路径解析必须一起改，否则「装出来」只是文件被拷走**：
        ① `pipeline.cpp` 的 `resolve_coolrt_root` 里构建期注入的源码路径改成**存在才用**，
        并补一级安装布局（`<prefix>/bin/..`）；② `frontend/main.cpp` 新增
        `resolve_include_dir`，`coolcc/*.h` 的 `-I` 优先取**自身 exe 同级 `../include`**
        （构建树与安装前缀指向同一棵 `include/`），构建期注入值仅作回退。
        两条都对齐既有口径「按 exe 相对位置推导」，而不是各自烧一个绝对路径。
      - `Makefile` 加 `install` 目标（`PREFIX ?= /usr/local/cool`）。

      **测试 1 条**（353 → **354**）：`install_layout`（`tests/scripts/check_install_layout.sh`）
      装到构建目录里的临时前缀，**三档断言**：布局六件 + 包配置真能被 `find_package` 用起来
      + 编译器真能用（不带 `-I`、不设 `HACC_COOLRT_DIR`、从别的工作目录把 `vector_add.cu` 编成 PTX，
      断言 `.target`/`.entry`）。**反向验证**：摘掉 `install(DIRECTORY include/ …)` → 红
      （`缺少 include/coolcc/hacc_runtime.h`）；把 `haccConfig.cmake.in` 的 bindir 注入成 `binx`
      → 红（`find_package(hacc) 没有导出 hacc::hacc`）；两次恢复后均绿。

      **本轮踩到的两个坑（都记下来，同类下次直接查）**：
      1. **`@PACKAGE_INIT@` 只能由 `configure_package_config_file` 展开**。用 `configure_file(@ONLY)`
         会把它替换成空串 → `${PACKAGE_PREFIX_DIR}` 为空 → 路径算成 `/bin`，文件齐全但下游
         `find_package` 拿到一批不存在的路径，而且**只报一条 WARNING**（静默坏掉）。
      2. **CMake 在 Debian 类系统上不搜 `lib64`**（`FIND_LIBRARY_USE_LIB64_PATHS=OFF`），
         而 coolrt / hacc 都装到 `lib64`（对齐 CUDA）。后果：`-DCMAKE_PREFIX_PATH=<prefix>` 指对了，
         `find_library` / `find_package` 仍 NOTFOUND，**静默退到同工作区**。下游必须显式展开
         `<prefix>/lib64`（coblas 的 CMakeLists 已按此处理并写清原因）。

      **已知边界（写在这里，别当成待办）**：
      - 安装版**仍依赖 EDG（`cpfe`）与 `ptxas`** —— 它们是构建期依赖，跨机使用要
        `$HACC_CPFE` / `$HACC_EDG_BASE`。`install_layout` 在本机跑通**不证明**「目标机没有 EDG 也能用」。
      - 该测试对本机是「布局 + exe 相对解析」的回归锁；**它抓不到**「构建期默认路径恰好还存在」
        这类偏差（本机上源码树一直在）。真正的判据是换机器，或显式把
        `-DHACC_COOLRUNTIME_DIR=` 指到不存在的位置再装。
      - **`README.md` 的「构建与使用」已补「安装」一节**（2026-12-09，按用户明确要求
        直接改并提交；该文件原属「需人工批准」范围，若措辞需调整直接改这一节即可）。

## D. 已知缺陷（待排期修复）

> 详细记录（症状 / 复现 / 根因 / 绕过 / 修复方向 / 验收）在
> [known-issues.md](known-issues.md)。本处只列编号与排期诉求。

- [x] **KI-1 设备全局变量不跨 kernel 共享** —— ✅ 已修（[ADR 0007](adr/0007-module-granularity-per-tu.md)：
      模块粒度改为编译单元；回归测试 `tests/golden/e2e/dev_global_shared.cu`）。
      严重度**高**：跨 kernel 状态**静默失效**，不报错。M4.1 起存在，M4.4 e2e 发现。
      修复前绕过：单 kernel 内完成，或状态改放设备内存。修复方式（已实施）：把 module 从 kernel
      粒度上移到编译单元粒度（连带简化 `haccMemcpyToSymbolAll` 的 fan-out、消除 PTX 映像重复 N 份）。
      **决策见 [ADR 0007](adr/0007-module-granularity-per-tu.md)（Accepted，已实施）**；
      **建议优先于 M4.6**：用户一旦写多 kernel 程序即会撞上，且故障无提示。

---

## 已定（不必再议，供对照）

| 项 | 结论 | 依据 |
| --- | --- | --- |
| 许可证 | `Apache-2.0 WITH LLVM-exception` | [ADR 0005](adr/0005-licensing-and-edg-distribution.md) |
| EDG 分发 | CMake 按需拉取 + 固定 commit，不 vendor | [ADR 0005](adr/0005-licensing-and-edg-distribution.md) |
| 前端集成顺序 | 先阶段 A（IL）后阶段 B（回调） | [ADR 0001](adr/0001-edg-cpp-frontend.md) |
| 默认产物 | 一步到可执行 | [ADR 0003](adr/0003-host-stub-fatbin-registration.md) |
| `last error` 归属 | 依赖 coolrt A 层现有机制（零改动） | [ADR 0003](adr/0003-host-stub-fatbin-registration.md) |
| 设备产物分期 | 一期只到 PTX | 方案 §2、[ADR 0002](adr/0002-llvm-nvptx-device-backend.md) |
| 子集范围 | S0 / S1 / S2 分期 | [ADR 0004](adr/0004-cuda-cpp-subset-scope.md) |
| 主机桩 + 注册方案 | 内嵌映像 + 惰性注册 | [ADR 0003](adr/0003-host-stub-fatbin-registration.md) |
| 命名 | 前端 `coolfe++`、设备端 `coolicc` | [README](../README.md)、方案 §4.1 |

---

## 维护约定

- 本文件是**活文档**：闭环一条即勾选并补落地指引；新增决策点直接追加到对应分组。
- 决策落地后，须回写 [compiler-implementation-plan.md](compiler-implementation-plan.md) 或新增 / 更新 ADR
  （Architecture docs that require human approval before editing，见 [AGENTS.md](../AGENTS.md)）。
- 本清单**不替代**方案 §13（已拍板项）与各 ADR，仅汇集「待定」点。
