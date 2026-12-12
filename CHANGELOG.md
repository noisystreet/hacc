# Changelog

本项目遵循 [Keep a Changelog](https://keepachangelog.com/zh-CN/1.1.0/) 与语义化版本（SemVer）。

## [Unreleased]

### Added

- **ctxas 接线（M1，2026-12-12）**：`tests/CMakeLists.txt` 新增 `hacc_add_ctxas_test()`，与
  `hacc_add_ptxas_test()` 并列；四条 PTX 兜底各配一份 ctxas 语义校验
  （`atomic_incdec` / `atomic64` / `cp_async` / `wmma`），另加一条负向
  `golden_device_ptx_ctxas_negative`。
  **为什么要接**：ptxas 只在装了 CUDA toolkit 的机器上可用（找不到时那 4 条只是 SKIP），
  而 ctxas 只吃文本 PTX、不链 LLVM/EDG，**没装 toolkit 也能拦 PTX 语义缺陷**
  （ctxas plan §3 G1）。两者是并存关系：ptxas 保留为交叉验证，ctxas 是常驻那条腿。
  **硬指标（M1 的唯一判据）**：把真实产物里的助记符写坏，ctxas 必须变红 ——
  由 `check_ctxas_negative.sh` 注入 `ld.param` → `lld.param`，断言必须报「未知指令 lld」。
  反向验证：把注入改成不改文件 → 该测试立刻红（「这道关口是空转的」），恢复后绿。
  **三态已实测**：找到 ctxas → 5 条真跑（`check` 输出 `OK（426 个 token）`）；
  用 `-DHACC_CTXAS_EXECUTABLE:STRING=` 清掉 → 5 条记 **SKIP（rc=77）而不是 FAIL**
  （无 ctxas 的机器照样能跑质量门，`check-strict` 才会判失败）。
  `make check` 360 → **365**。

- **64 位 / double 原子**（2026-12-09，与 coolruntime 同轮）。重载集合照抄 CUDA 头：
  `atomicAdd/Exch/CAS` 的 `unsigned long long`、`atomicMin/Max/And/Or/Xor` 的 `long long`
  与 `unsigned long long`、`atomicAdd(double)`（sm_60+）。

  **hacc 侧零代码改动** —— 现有 `atomicrmw` 机制按「EDG 类型的符号性（`ik_unsigned_long_long`）
  + 元素位宽」分派，对 64 位天然可用。缺的只是声明与验证，这条值得记下来：**先查机制再动手**，
  比先写实现省一轮。

  **探针（`build/spike_atomic64/`，手写 `.ll` + `llc-19 -mcpu=sm_89` + `ptxas`）**：

  | 操作（i64） | 落到 |
  | --- | --- |
  | `add` | `atom.global.add.u64` |
  | `max`（有符号 / 无符号） | `atom.global.max.s64` / `.max.u64` |
  | `min`（有符号 / 无符号） | `atom.global.min.s64` / `.min.u64` |
  | `exch` / `and` / `or` / `xor` / `cmpxchg` | `atom.global.{exch,and,or,xor,cas}.b64` |
  | `fadd double` | `atom.global.add.f64`（sm_60+） |

  **全部单条，没有 CAS 重试循环** —— 与 `atomicInc/Dec` 那次「语义能表达、形态不能」不同，
  所以形态断言可以逐条锁。

  **两处口径**：① **没有 `atomicAdd(long long*)`**，CUDA 也不提供，别按对称性补；
  ② `long long` / `unsigned long long` 必须重载区分，判错符号是**静默错值**（`-1` 当无符号
  就是 `2^64-1`）。

  **测试 6 条**（`make check` 354 → **360**）：frontend / PTX / 形态 / ptxas + e2e build/run。
  数值分四层：竞争（128 线程 add）/ **宽度**（`add 0x1_0000_0000` 必须保留 2^32，32 位实现会变 0）/
  **符号语义正反各一**（`atomicMax(ull)` 收下 2^63；`atomicMax(ll)` 忽略 -1）/ 旧值约定。
  形态断言要求 11 条指令**同时**存在且无 `.extern .func`（只写 `.max` 时符号性写错也能过）。

  **反向验证**：把 `is_unsigned` 强制成 `false` → 数值红（`got 0x0, want 0x8000…`）
  **且**形态红（`max.u64` 消失，只剩 `max.s64`）。教训复现一次：第一次只跑
  `ctest -R ..._instr`，读的是上次的 PTX、形态断言假绿 —— **改编译器后必须整组重跑**。

  **顺带**：负向样本 `diag_atomic_type_unsupported.cu` 从 `double` 迁到 `short`
  （实现一个类型就会让「拿它当样本」的负向用例翻绿，C35 的老规矩：改样本不是删用例）。

- **可安装的编译器：`cmake --install` / `make install`（C36）**（2026-12-09）。
  **此前 `install(` 全仓零命中** —— 三个可执行只能在构建树里用（`<repo>/build/hacc`），
  下游 coblas 因此只能靠 `../hacc/build/hacc` 这种相对路径硬编码来定位编译器；
  除了「三仓原地摆好、各自 `make build`」，任何其它使用方式都不成立。

  安装布局（对齐 coolruntime 的 `/usr/local/cool/{bin,include,lib64}`）：
  `bin/{hacc,coolfe++,coolicc}`、`include/coolcc/`（随编译器分发的运行时头）、
  `lib64/cmake/hacc/haccConfig.cmake`（`find_package(hacc CONFIG)` → `hacc::hacc` 等导入目标）。

  **配套的两处路径解析修正**（否则「装出来的编译器」只是文件被拷走、实际仍指着构建树）：

  - `pipeline.cpp` 的 `resolve_coolrt_root`：构建期注入的源码路径改成**存在才用**，
    并补一级「安装布局」（`<prefix>/bin/..`）。原实现在装出去的二进制里无条件返回构建机
    源码路径，换台机器就变成「主机编译阶段报一个与真实原因无关的错误」。
  - `frontend/main.cpp` 的 `resolve_include_dir`：`coolcc/hacc_device_decls.h` 的 `-I`
    优先取**自身 exe 同级 `../include`**（构建树 `<repo>/build/coolfe++` 与安装前缀
    `<prefix>/bin/coolfe++` 都指向同一棵 `include/`），构建期注入值仅作回退。
    这与 driver 给主机代码拼 `-I` 的既有规则（`dir_of(self)/../include`）口径一致。

  **测试 1 条**（`make check` 353 → **354**）：`install_layout` —— 装到构建目录里的临时前缀后
  **两档都断**：① 布局六件（三个可执行 / `include/coolcc/hacc_runtime.h` / 两个 cmake 文件）；
  ② 真能用（不带任何 `-I`、不设 `HACC_COOLRT_DIR`、从别的工作目录把 `vector_add.cu` 编成 PTX，
  断言 `.target` 与 `.entry`）。**反向验证**：摘掉 `install(DIRECTORY include/ …)` → 红
  （`缺少 include/coolcc/hacc_runtime.h`），恢复 → 绿。

  **已知边界（不是缺陷，是 EDG 作为构建期依赖的现实）**：安装版仍依赖 EDG（`cpfe`）与 `ptxas`，
  跨机使用时需 `$HACC_CPFE` / `$HACC_EDG_BASE`（或装好 EDG 树）。`install_layout` 在本机跑通
  只证明「布局 + exe 相对解析」成立，**不证明**「目标机没有 EDG 也能用」。

- **`cp.async`（sm_80+）：全局 → shared 的异步拷贝**（2026-11-27，为 coblas 的 double buffering 立项）。

  三条内建 `__pipeline_memcpy_async` / `__pipeline_commit` / `__pipeline_wait_prior`
  （声明在 coolrt 的 `device_builtins.h`，两侧同轮落地）。

  **两条实测（材料 `build/spike_cpasync/`）**：

  - `llvm.nvvm.cp.async.{ca,cg}.shared.global.{4,8,16}` 落**单条** `cp.async` 指令；
  - **`commit_group` / `wait_group` / `wait_all` 的 intrinsic 不落指令** —— 存在、能过
    verifier、llc 退出码 0，但 PTX 里是 `.extern .func` + `call.uni`（未定义外部调用）。
    与 S1 的 `vote.*` 名字写错同型陷阱：**「intrinsic 存在」≠「后端有指令选择」**。
    所以这两条走**内联汇编**（全仓第 3 处，前两处 bar.red / shf）。

  长度只认 **4 / 8 / 16 且必须是编译期常量**，否则 fail loud —— 不静默降级成同步拷贝
  （那会制造「以为在异步」的性能假象）。地址空间：dst 补 `addrspace(3)`、src 补
  `addrspace(1)`，实参已在该空间时是 no-op。

  **测试 7 条**（`make check` 346 → **353**）：负向诊断 + frontend/PTX/形态/ptxas + e2e build/run。
  形态断言要求「三条指令都在 **且** 无 `.extern .func`」。**反向验证两次**：
  宽度恒为 `.4` → **数值红、形态绿**（证明双档互补）；不发 wait → **形态红 + 数值红**。

- **`-arch=native` + 未指定 `-arch` 时的提示**（B1 的补完，2026-11-26）。
  **此前 B1 的「三级优先」只实现了一级半**：`pipeline.hpp` 里 `arch = "sm_80"` 是硬编码默认值，
  全仓**没有**查设备的代码（hacc 不链 coolrt），回退提示也没实现。于是**所有人都在不知情地
  用 sm_80 编**，而 sm_80 的 PTX 在更新的卡上照样能跑 —— 340 个测试、bench 全绿，只是用不到
  本机架构的编译目标级优化。

  现在：
  - `-arch=native` → `dlopen("libcuda.so.1")` + `cuInit` / `cuDeviceGet` /
    `cuDeviceGetAttribute(COMPUTE_CAPABILITY_MAJOR|MINOR)` 探测，映射为 `sm_XY`。
    **不引入构建期 CUDA 依赖**（不 include `<cuda.h>`，属性编号 75/76 直接写死并注明出处），
    所以没装 Toolkit / 没驱动的机器照样能构建。探测失败**报错退出**，不静默降级。
  - 未指定 `-arch` → 仍用 `sm_80`，但**现在会打印一行提示**（B1 要求过、此前没做）。
  - 第 2 级从「未指定就自动查」改成「`native` 显式请求」：B7 要求同一源码产出同一 PTX
    （golden 可复现），自动探测会把构建机环境悄悄混进产物 —— 下游 coblas 会把 PTX
    内嵌进库分发。代价是「有卡但不给 `-arch` 时仍用 sm_80」，所以那条提示变得必须。

  **本机实测**：`-arch=native` → `sm_89`；未指定 → sm_80 + 提示；
  `CUDA_VISIBLE_DEVICES=""`（无可用设备）时 `-arch=native` → rc=2、不产生产物。
  `make check-strict` **346/346、零 SKIP**（新增的 stderr 提示不影响任何既有用例）。

  **性能实测：无变化**。coblas 换成 sm_89 后 SGEMM/HGEMM 各尺寸差异 <0.2% —— 现有内核是
  朴素的 CUDA core / wmma m16n16k16 实现，没用到 sm_89 特有指令。这次修的是**正确性与
  可观测性**，别指望换 arch 提速。

  > 这条是**被下游查出来的**：coblas 新加的 `coblasGetProperty(COBLAS_PROPERTY_COMPILED_SM)`
  > 把内嵌 PTX 的 `.target` 暴露出来，一眼看到 sm_80 ≠ 设备 sm_89。

- **环形计数器原子（C16 补遗收尾）：`atomicInc` / `atomicDec`**，跨仓同轮落地
  （coolrt 只加两条声明）。**C16 表到此只剩已否决的 `printf` 一行。**

  **立项假设被自己的 spike 推翻**：原计划写着「`atomicrmw` 表达不了
  `old >= val ? 0 : old+1` 的环形语义，必须用 `llvm.nvvm.atomic.load.inc/dec.32`」。
  实测（材料 `build/spike_atomic/`）：LLVM 19 的 `atomicrmw` **已有** `uinc_wrap` /
  `udec_wrap`，`Instructions.h` 里的语义注释与 CUDA 一字不差。但它**不能直接用** ——
  NVPTX 后端没有对应指令选择，PTX 里是 `atom.global.cas.b32` 加分支的重试循环；
  改走 nvvm intrinsic 才是单条 `atom.global.{inc,dec}.u32`。
  **一句话结论：语义上 atomicrmw 能表达，形态上不能。**

  用例 `tests/golden/e2e/atomic_incdec.cu`，三层断言：竞争段 128 线程打同一地址、
  上界远大于线程数（终值必须等于线程数）；环形 inc/dec 的**返回值与生效值逐次断言**
  （序列错一位即暴露）；`old == val == 0` 边界专测 inc 判的是 `>=` 而非 `>`。
  形态断言 `..._atomic_incdec_instr` 要求 `atom.global.inc.u32` + `atom.global.dec.u32`
  同时命中，且**不得**出现 `atom.global.cas.b32` 与 `.extern .func`。
  `make check` **340 → 346**。

  **两次反向验证（结果互补，两条都值得记住）**：
  ① 把 inc 的 intrinsic 换成 dec → **数值 9 条红、形态全绿**（PTX 里 inc/dec 两条指令
  都在，只是绑错了语义 —— 同型映射错只有数值能抓）；
  ② 把实现换回 `atomicrmw uinc_wrap` / `udec_wrap` → **数值全绿、只有形态红**
  （CAS 循环的数值完全正确）。②正是「只做数值 e2e 等于没测形态」的又一次实证。

- **字节选择与漏斗移位（C16 补遗）：`__byte_perm` / `__funnelshift_l` / `__funnelshift_r`**。
  三条都映射到**单条 PTX 指令**，跨仓同轮落地（coolrt 只加声明，纯头文件改动）。

  **spike 先行的收获（材料 `build/spike_c16/`）**：
  - `__byte_perm` → `llvm.nvvm.prmt(i32,i32,i32)` 存在且一一对应 → `prmt.b32`；
  - `__funnelshift_l/_r` → `llvm.fshl.i32` / `llvm.fshr.i32` **不落单指令**：语义对、
    也不产生外部调用，但 LLVM 19 的 NVPTX 后端把它展开成 `and/shl/shr/not/or`
    五六条。所以走**内联汇编** `shf.{l,r}.wrap.b32` —— 这是全仓第二处内联汇编
    （第一处是 `bar.red`，C17），理由相同：目标指令存在、但没有能落上去的 intrinsic。
  - **wrap 不是 clamp**：`__funnelshift_l/_r` 是 `shift & 31`，`_lc`/`_rc` 才是
    `min(shift, 32)`。依据是**本机 CUDA 头** `/usr/local/cuda/include/sm_32_intrinsics.h`
    的原文注释（离线可查，不靠印象）。本仓只提供非 `c` 的两条，头注释写明差异。

  用例 `tests/golden/e2e/byte_perm_funnel.cu`：`__byte_perm` 覆盖 7 个选择子
  （含 **8..15 的符号扩展**：`0x8888` → `0xFFFFFFFF`、`0x9999` → `0x00000000`），
  漏斗移位覆盖 shift ∈ {0,1,4,16,31,**32**,**33**}，后两档是 wrap-vs-clamp 的判据。
  所有输入都由主机传入，避免常量折叠（AGENTS ④）。主机参考实现之外另设**手算锚点**，
  防止「参考实现也写错」时两边一起绿。
  形态断言 `..._byte_perm_funnel_instr` 要求 `prmt.b32` + `shf.l.wrap.b32` +
  `shf.r.wrap.b32` 同时命中，且**不得**出现 `.extern .func`。`make check` **335 → 340**。

  **两次反向验证**：① 把 `shf.l.wrap` 注入成 `shf.l.clamp` → 数值精确红在 shift=32/33
  （`got=0x123456F8 want=0x89ABCDEF`，即 clamp 取 lo、wrap 取 hi）＋ 形态红；
  ② 交换 `prmt` 的 x/y → 数值 6 条红、**形态仍绿**（同型实参顺序错只有数值能抓，
  与 wmma 的 A/B 传反同类）。

- **KI-3 红线 ②：wmma 数据指针的 32 字节对齐诊断**：`cool_wmma_load_*` / `cool_wmma_store_d_row`
  的数据指针若**可证明**不足 32 字节对齐，现在编译期报错并给出源位置；
  以前这种写法编得过、跑得动、只有数值错（KI-3 记的第 2 个例子正是 `a + 1`）。

  **口径是「可证明才报错」，不是「一律假设」**：
  - 能静态确定的 → 拒绝：显式 `aligned(N)`、对象自身类型的自然对齐、**常量**元素偏移。
    偏移走 `gcd(基址对齐, |idx| * 元素大小)`，所以 `sa + 1`（f16，偏移 2 字节）降到 2、
    `sa + 8`（16 字节）降到 16，而 `sa + 16`（32 字节）仍是 32 —— 都实测过。
  - 证不出来的 → 放行：**内核参数指针**是典型（它指向的全局内存在 CUDA 下由调用方保证
    256 字节对齐，编译器无权假设它错）。把参数按「指针大小 8 字节」算会误杀 `wmma.cu`
    这类正常写法 —— 反向验证 B 实测到了这一点。

  新增 `pointer_alignment` 一族（元素大小一律**手算**：本模块没有设 DataLayout，
  空布局下 `getABITypeAlign` 不可信；对齐属性的落点是 `a_variable::alignment`，见 C31）。
  纯 hacc 侧，coolrt 零改动；语言子集不变（这只是诊断）。

  用例两面都锁：`tests/golden/e2e/diag_wmma_misaligned.cu`（必须编译失败，
  `check_diag_position.sh` 校验行号 17、`check_diag_fail.sh` 校验「要求 32 字节对齐」）
  ＋ `tests/golden/e2e/wmma_align_ok.cu`（数组本身 / `+16` / 参数指针三种合法写法必须放行）。
  **正向那条是必需的**：没有它，把检查写严到误伤合法代码，负向用例照样全绿（C20 的教训）。
  `make check` **331 → 335**。

  **两次反向验证**：① 关掉检查（等价回到 KI-3 旧行为）→ 两条负向用例红
  （"预期编译失败，但 hacc 成功退出"），正向仍绿；② 把「证不出来」也当成错位 →
  `wmma_align_ok` **与既有 `wmma.cu` 同时红**，正好证明正向用例守着「不误伤」这条线。

- **range-based `for`（C35 S-4）**：`for (int v : a)` 此前报
  `不支持的语句 kind（… range-for、asm、coroutine 暂不支持）`。

  **TODO 里「一个 handler + `kStmtTable` 一行」的成本估算实测不成立**，值得记下来：
  EDG 确实把语义降成了 il_def.h 描述的那套展开
  （`__range` / `__begin` / `__end` + `__begin != __end` + `++__begin` + `v = *__begin`），
  但**这四个变量都没有对应的 `stmk_decl` / `stmk_init`** —— 语句链里根本没有它们，
  只有变量自己挂的 `init_kind=initk_dynamic` + `dynamic-init`。后端必须自己物化四处初始化。

  另两个实测事实：
  1. `__range` 的类型是 **`int (&)[N]`**，初始化表达式是 `eok_reference_to`；`__begin` 的
     初始化里还有 `eok_ref_indirect`。而 **a_type 里引用就是 `tk_pointer`**
     （il_def.h: "Also used for references in C++"），所以不需要新增类型映射。
  2. 这两个 `eok_` **只对 `compiler_generated` 节点放行**（`require_generated_reference`）：
     用户手写的 `int& r = x;` 仍然 fail loud，**语言子集（ADR 0004）没有扩大**。

  **踩坑**：隐藏变量**没有 `source_corresp.name`**，把空指针交给 `CreateAlloca` 的 Twine
  会**直接段错误** —— 症状是 `coolicc` 无任何诊断、退出码 139，比报错难查得多。
  现已给占位名 `hacc.tmp`。

  用例 `tests/golden/e2e/range_for.cu`：局部数组求和、迭代次数、迭代变量每轮更新
  （`last` 必须是末元素）、**`__shared__` 数组**（引用指向 addrspace(3)，与 generic 槽位之间
  需要一次显式转换）、浮点元素。形态断言 `..._range_for_shared` 要求 `ld.shared.u32` 与
  `__shared_sh+4`（元素步进 4 字节）同时命中。
  **注意形态断言锁不了循环指令**：`-O2` 把三处定长循环整个展开，`bra`/`setp` 一条不留
  （与 C27 递归被闭式化成等差数列同源）。`make check` **326 → 331**。

  **反向验证**：把迭代变量的取值提到循环外（只取一次）→ e2e 数值 4 条红
  （`out[0] got=21 want=24`、`out[2] got=7 want=9` …），且共享数组那条形态断言同时红
  （只剩 `[__shared_sh]`、没有 `+4`）—— 双档都有效。

- **指针相减 `p - q`（C35 S-5）**：此前报 `不支持的运算符 "pd"`。IL 里的枚举名实为
  **`eok_pdiff`**（il_def.h: "Pointer difference … returns an integer (ptrdiff_t)"），
  `pd` 只是 `db_operator_names[]` 的可读名 —— TODO 原记的 `eok_pd` 已订正。

  实现为 `(ptrtoint p - ptrtoint q) / sizeof(*p)`，即 GEP 的逆运算；除数不手算 sizeof，
  而用 `&((T*)null)[1]` 的 ptrtoint（GEP 常量表达式）交给后端按 DataLayout 折叠。
  新增 `OpClass::PtrDiff` + `emit_pointer_diff`（纯 hacc 侧，coolrt 零改动）。
  **实测确认 EDG 不会预先把差值缩放**（否则 `float*` 那组会算成 0）。

  用例 `tests/golden/e2e/ptr_diff.cu`：正距离 / 负方向 / `float*` 的 ÷4 缩放 /
  **64 位结果** / 顺带回归指针比较。64 位那组是必要的：`out[]` 是 int，存之前已截断，
  而 `-O2` 把 i32 的 `sdiv` 折成**裸 `shr.u64`**（负数靠截断才碰巧对）；存进 `long long`
  才真正要求除法的符号语义。形态断言 `..._ptr_diff_scaled` 要求 `sub.s64` + `shr.u64`。
  `make check` **321 → 326**。

  **反向验证**：把除数乘 2 → 数值 5 条红（`out[0] got=3 want=7` …），指针比较两条仍绿
  （它们不经过缩放，正说明断言分层是对的）。

- **二维 / 多维数组下标（C35 S-1，修的是真 bug 而非子集限制）**：`__shared__ float A[4][4]`
  的 `A[i][j]` 此前**编译期就炸**：`error: base of getelementptr must be a pointer`
  （IR 是 `getelementptr [4 x float], [4 x float] %4`）。coblas 的 sgemm/hgemm 至今靠
  「一维化 + 手算下标」绕开，就是被这条挡的。

  **根因有两处，都在下标翻译里**：
  1. GEP 的 base 直接用 `translate_expr` 取 —— 而 base 若是**数组**（`A` 或 `A[1]`），
     这条路径会把它当 rvalue load 出来，得到一整段 `[4 x float]` **值**，再当 GEP base 用。
     现在按 base 的类型分叉：**数组取地址**（`translate_expr_address`）、**指针取值**。
  2. 部分下标（`A[1]`，结果类型仍是数组）在右值路径上也被 load 成数组值。C 里数组不能
     当值用，它的 rvalue 语义就是「退化成首元素地址」——已按此处理，与 `eok_array_to_pointer` 一致。

  用例 `tests/golden/e2e/array_2d.cu`：共享内存二维数组逐点读写、局部二维数组、
  部分下标当指针（`const int* row = A[1]`）、行退化后的指针算术（`*(A[2] + 1)`）。
  **下标一律掺 `threadIdx.x`**，否则常量折叠会把 `[1][2]` 折成基址、`+24` 都看不到，
  用例就白测了（第一版探针正是如此）。形态断言 `..._array_2d_shared` 要求
  `st.shared` 与 `ld.shared` 同时命中（证明真的走共享内存）。`make check` **316 → 321**。

  **反向验证**：把 GEP 索引注入成常量 0 → 数值档 8 条同时变红
  （`out[1] got=0 want=12` …），且 `st.shared` 消失导致形态档也红 —— 双档都有效。

  **连带**：`agent_space/coblas-hacc-gaps.md` 里「`__shared__` 数组不能用二维下标」
  这条约束已作废（标注为已修）；coblas 内核要不要改回二维写法属其自身的可选优化。

- **自增/自减四种形态（C35 S-3）**：`++x` `--x` `x++` `x--`。IL 里是**四个不同节点**
  `eok_pre_incr` / `eok_pre_decr` / `eok_post_incr` / `eok_post_decr`（实测 dump），
  都是单操作数左值。**注意后置此前也不支持**，不是只有前置缺。

  语义按 C：左值地址**只求值一次**；结果值**前置 = 新值、后置 = 旧值**（最容易写反的地方）；
  步长按类型 —— 整数 `±1`、浮点 `±1.0`（PTX `add.rn.f32`）、指针 `±1` 个**元素**（GEP 缩放，
  不是 ±1 字节）。

  用例 `tests/golden/e2e/incrdecr.cu`：四种形态 × int/float/pointer，外加
  `a[j++] = 5` 证明带副作用的左值不会算两遍。**数值全部来自内核参数**，不用字面量 ——
  第一版用字面量时 `add.f32` 被常量折叠成 0，形态断言成了空转（AGENTS ④ 的老坑，又踩一次）。

  形态断言 `golden_device_il_to_ptx_incrdecr_arith` 要求 `add.s32` 与 **`add.rn.f32`** 同时命中
  （PTX 浮点加法带 `.rn`，按 `add.f32` 搜会搜不到）。`make check` **311 → 316**。

  **反向验证**：把 `return is_post ? old : next;` 改成 `return next;` →
  `incrdecr FAILED: int[0] got=8 want=7` / `int[3] got=8 want=9` /
  `a[j++]=5 之后 a[0]=0`（j++ 求值成 1，写到了 a[1]）/ `float got=8.00`。
  **形态断言此时仍绿** —— 它只证明「加法存在」，取旧值/新值只能靠数值侧。

  **顺带**：`diag_bad_op.cu` 的样本从 `++x` 换成逗号运算符 `,`（实测仍报
  `不支持的运算符 ","`），并同步期望行号（15 → 16）与正则。

- **三目运算符 `?:`（C35 S-2）**：IL 里是 `eok_question`（**不是** `eok_conditional`），
  operands 是**三节点链** `cond → then → else`，且节点自身的 `operation.type_kind` 是
  `tk_unknown` —— 结果类型只能取 `expr->type`。

  **必须短路**：`p ? f() : g()` 只执行被选中的分支，所以翻成 `br` + `phi` 而不是 `select`
  （后者两个操作数都已求值，副作用会无条件发生）。与 `&&`/`||` 同一个坑：分支里若再嵌
  短路或三目，插入点会移动，因此「分支结束块」必须现取 `GetInsertBlock()`。

  两分支的类型必须已等于结果类型（EDG 会插入常用算术转换）；不一致时 **fail loud**，
  不按猜测的宽度/符号静默转换。

  用例 `tests/golden/e2e/ternary.cu`：正负两方向 + 嵌套三目 + float 分支 + 指针分支，
  并用带副作用的设备函数证明**短路**；形态断言 `golden_device_il_to_ptx_ternary_selp`
  要求 PTX 里出现 `selp`（O2 会把常规三目折成谓词指令，`bra`/`call.uni` 都不该断言）。
  `make check` **306 → 311**。

  **反向验证**：把翻译改成「两分支都求值 + select」→ `e2e_hacc_ternary_run` 立刻变红，
  报 `短路失效 then=1 else=1 want then=1 else=0`（注意形态断言此时仍绿 —— 它不管短路，
  短路只由数值侧守住；这也是必须两档并存的原因）。

  **顺带**：`diag_bad_op.cu` 原来拿 `?:` 当「不支持的运算符」样本，实现后该负向用例翻绿，
  已换成前置自增 `++x`（C35 S-3，仍未实现），并同步 `diag_position_bad_op` 的期望行号
  与 `diag_operator_named` 的正则。

### Fixed

- **PTX 形态兜底测试不再依赖 `PATH`，也不再可能「静默消失」**（2026-11-27）。
  `golden_device_il_to_ptx_atomic_incdec_ptxas` 原本直接写裸 `ptxas`：命令名解析发生在
  **运行期**，找不到时 ctest 把测试标成 **`Not Run`**（既不是 FAIL 也不是 SKIP），真正原因
  `Could not find executable ptxas` 只出现在 `--output-on-failure` 里 —— 其余 345 条照常绿，
  极易被误读成代码回归（本轮是提交时被 pre-commit 拦下才发现）。

  现在 `tests/CMakeLists.txt` 顶部统一 `find_program(HACC_PTXAS_EXECUTABLE ptxas HINTS
  /usr/local/cuda/bin $ENV{CUDA_HOME}/bin $ENV{CUDA_PATH}/bin)`，所有 ptxas 测试走
  `hacc_add_ptxas_test()`：找到就用**绝对路径**汇编（本机实测：不把 CUDA 加进 `PATH` 也命中
  `/usr/local/cuda/bin/ptxas`）；找不到则在配置期 `message(WARNING)` 打出补法，并注册一条
  **显式 SKIP**（`exit 77` + `SKIP_RETURN_CODE 77`）。

  **顺带修掉同类隐患**：`golden_device_ptx_wmma_ptxas` 原本是「找不到 ptxas 就不注册」，
  在没 toolkit 的机器上会**静默消失**（总数少一条，而 `check-strict` 靠 `grep ***Skipped`
  计数，抓不到「凭空消失」）。现在两条走同一 helper。

  **两个门禁的语义差别（一并验证）**：`make check` 允许 SKIP（打印 `⚠ 2 个测试被 SKIP`）；
  `make check-strict` 判失败（`✗ 2 个测试被 SKIP`，退出码 2）。
  **反向验证**：注入 `-DHACC_PTXAS_EXECUTABLE=`（空值；**`-NOTFOUND` 不行** —— CMake 对
  NOTFOUND 会重新搜索，`make` 的 configure 步骤会把它自愈回「找到」，第一次注入就是这么
  假绿的）→ 两条变 `***Skipped`、`check-strict` 退出码 2 → 回滚 → `346/346` 零 SKIP、退出码 0。

- **`--emit=module` 不再在构建目录留下 `<stem>.ptx`**。module 模式内部会先产 PTX
  再读它渲染 `.cpp`，但清理列表 `intermediates_for` 走了 `emit != Exe` 的早返回，
  只清了 IL。补上 module 分支，把 PTX 一并删掉（实测曾在 `build/` 下逐次堆积）。

- **shared 变量的默认对齐不再被抬到 8（L7）**。C31 为了让 `aligned(32)` 生效，
  写了 `setAlignment(max(v->alignment, 8))`，依据是当时文档里的一句
  「LLVM 对 shared 全局的默认就是 8」——**实际默认是 4**。于是裸
  `__shared__ float` 数组被从 4 抬到 8，LLVM 生成了更慢的指令序列：
  sgemm 1024³ 从 **3226 掉到 2578 GFLOPS（-17%）**，而数值完全正确，
  所有数值断言一条没红。

  现在改成「只有 `alignment > 4` 才显式设」，wmma 的 `aligned(32)` 不受影响，
  性能回到 **3225 GFLOPS**。

  新增形态断言 `golden_device_il_to_ptx_sgemm_reg_shared_align`：
  `.shared .align 4` 必须命中且 `.shared .align 8` 必须不命中 ——
  这种「数值对、性能错」的回归只有形态断言拦得住。

### Changed

- **诊断文案：说出具体是哪个运算符（C25）**。此前未收录的运算符一律报
  「不支持的运算符」+ 一份笼统清单，用户无法判断是**自己写法越界**还是
  **编译器没收录** —— C20（`bool`）、C22（断言）、C24（`const` 聚合）三次都栽在这上面。

  现在直接查 EDG 自带的 `db_operator_names[]` 打出名字：

  - 符号类 → `不支持的运算符 "?"；子集尚未收录（可能是写法超出 M1.2.3…）`
  - 命名类 → `不支持的运算符 "class rvalue adjust"（IL 中记作 eok_class_rvalue_adjust）；…`

  后半句给的是 `--emit-il-text` 里的写法，可以直接拿去 grep IL。

  *一个坑*：符号类运算符没有对应的 `eok_` 标识符形状，硬拼会得到 `eok_?` 这种误导
  内容，故只对「字母开头」的名字生成 IL 名。

  用例 `diag_operator_named` 要求运算符名带引号出现，退化回笼统文案即变红。
  `make check` 275/275。

### Fixed

- **`const` 聚合局部变量（C24）**：`const float3 v = ...; v.z` 此前编不过，报
  「不支持的运算符」，去掉 `const` 才正常。

  根因不是类型映射，而是 **EDG 在成员访问上多插了一个 `eok_class_rvalue_adjust`**
  （C++ 类右值调整）。它对 POD、无基类类型是**恒等变换**，hacc 未处理即落到兜底
  `fail`。修法：右值与左值两条路径各加一条恒等透传。

  **诊断教训（与 C20 同一类）**：错误信息指向表达式，真实成因却是限定符 —— 用户无法
  从中猜到自己该去掉 `const`。

  反向验证：移除右值特判 → `const` 版精确复现原错误、非 const 版仍正常。
  `make_vectors.cu` 已**恢复 `const` 写法**，成为该修复的回归。`make check` 274/274。

  *排查手法*：两版 IL 把 `@<addr>` 规范化后再 diff（直接 diff 有上万行地址噪声），
  再按 `operation.kind` 做计数差，一步定位到具体 `eok_`。

### Added

- **`--emit=module`：给库生成可链接的设备映像（C34）**。解决 coblas 报的缺口 —— hacc
  没有可链接目标，库无法静态持有内核，只能运行时读 `.ptx` 文件。

  根因比「缺 obj 输出」更具体：桩的内核名单来自**源码改写器的 `<<<>>>` 启动点扫描**，
  纯 kernel 库（无启动调用、无 `main`）拿到空 stub。新模式改从 **PTX 的
  `.visible .entry`** 解析名单，生成自包含的 `.cpp`：

  ```cpp
  namespace hacc_module_<stem> {
      static const unsigned char kImage[] = {...};
      const unsigned char* image(size_t* size);
      const char* const* kernel_names(size_t* count);
  }
  ```

  只依赖 `<stddef.h>`，不 include 任何 hacc 头；命名空间按 stem 派生，多 `.cu` 不冲突。

  端到端验证用 coblas 的真实 SGEMM 内核：生成 → 独立编译 → 加载 → 启动 →
  `C[0] = 384.0` 正确。用例 `e2e_module_emit` 含自包含性断言。
  反向验证：名单改回空（模拟旧行为）→ 红。

### Changed

- **FP16 GEMM：修 B 的载入 coalescing，1024³ 从 2021 → 3228 GFLOPS（C33）**。
  **只改了 4 行**（线程映射）。

  | 尺寸 | 改前 | 改后 | 提升 |
  | --- | --- | --- | --- |
  | 256³ | 1427 | 1655 | +16% |
  | 512³ | 1910 | 2933 | +54% |
  | 1024³ | 2021 | **3228** | **+60%** |

  问题：B 的 tile 载入写成 `j = idx/TILE; kk = idx%TILE`，线程递增时 `kk` 先变，
  全局地址 `b[(k0+kk)*N + ...]` 每步跳 N 个元素 —— 32 个 lane 各占一个 sector，
  每 32 字节只用 2~4 字节。改成 `kk = idx/TILE; j = idx%TILE`（lane 间地址连续），
  写 shared 时再转置。代价是 shared 写跨步，但 shared 带宽比 DRAM 高一个数量级。

  **尺寸越大收益越大**（256³ 只 +16%，1024³ +60%），印证 arXiv 2608.10103 的结论：
  大矩阵下性能跟内存系统行为走，不是 Tensor Core 利用率；它的 Table XII 用同一个
  「转置读」变体测到 3.1× 差距。

  改后正好追平 f32 寄存器分块版（3226）—— 两种完全不同的算法撞到同一吞吐，
  说明瓶颈在同一个地方。

### Added

- **FP16 GEMM：多 tile + K 循环累加（C32）**：每 block = 1 warp 算一个 16×16 tile，
  K 按 16 步循环累加，**256³ 的 65536 个元素 worst diff = 0**。

  写法上唯一要注意：四个 fragment 结构体名不同是刻意的，`fc = fd` 编不过；
  累加用指针 cast 做 in-place（`(cool_wmma_frag_c*)&fd`）。

  **重要结论：朴素 FP16 只有 1427 GFLOPS，比 f32 寄存器分块版（3226）还慢。**
  Tensor Core 的算力完全没兑现 —— 每 block 仅 1 warp（occupancy 极低）、
  K 每步两次 `__syncthreads()`、无 double buffering、每步重载全局。
  **拿到 mma 指令 ≠ 拿到 mma 性能**，差距在工程（多 warp 协作 tiling + pipeline），
  不在指令。下一步该把 C28 的寄存器分块经验搬到 wmma 上。

### Fixed

- **`__shared__` 的 `__attribute__((aligned(N)))` 不生效（C31）**：PTX 一直只出
  `.shared .align 8`，而 wmma 的 load/store 要求 32 字节——之前没出错纯粹是
  「各数组大小恰为 32 的倍数 + 段基址对齐」的运气。

  根因：aligned 落在 **`a_variable::alignment`** 上（IL 里写着 `alignment: 32`），
  **不是** `a_type::alignment`（那是元素的自然对齐，float 得 4、`__half` 得 2）。
  取 `max(v->alignment, 8)` 设给 GlobalVariable 后，`.shared .align 32` 正常出现。

  形态断言已加 `.shared .align 32`；反向验证：去掉 setAlignment → 红。

### Added

- **FP16 矩阵乘 `__half` + wmma 全链路（C30）**：设备端 `__float2half` → shared →
  `cool_wmma_load_*` → m16n16k16 mma（f16×f16→f32）→ f32 输出，**实测 worst diff = 0**。

  之前的 `wmma_e2e.cu` 用 `unsigned short` 位模式表造数据，那是在没有 `__half` 时的
  权宜；现在走真实写法。

### Fixed

- **指针转换落到 `CreateIntCast` 生成非法 IR（C30）**：把 `__shared__` 数组传给
  `const void*` 形参时产生 `sext ptr addrspace(3) to ptr`，LLVM verifier 直接拒绝。
  `emit_scalar_cast` 此前只区分「浮点/非浮点」，指针被当整数。抽出
  `emit_int_or_ptr_cast`，指针走 `CreatePointerCast`。
  **这是 shared 数据进 wmma 的必经之路。**

### Added

- **FP16 标量 `__half` + `__float2half` / `__half2float`（C29）**。为 coblas/codnn 的
  FP16 路线打地基。

  `__half` 用 **`struct { unsigned short x; }`** 而非 `typedef unsigned short` ——
  后者会让 `h1 + h2` **静默变成整数加法**（编译通过、结果全错），比「编不过」危险得多。

  实现只发 `fptrunc` / `fpext`，llc 直接映射成 `cvt.rn.f16.f32` / `cvt.f32.f16`，
  **不需要任何 NVVM intrinsic**。形态断言锁这两条指令。

  测试里补了一条「近似值必须真的变了」：只查误差上界的话，一个「什么都不做」的
  假实现误差恒为 0，照样全绿。反向验证：把 `fptrunc` 换成直接截位 → 数值全红。

  尚未提供 f16 算术与 `__half2`；wmma 路径只要求 f16 位布局，现已满足。

### Changed

- **接入 LLVM 优化 pipeline，端到端默认 -O2（C27）**。`emit_ptx` 此前 `parse_ir_module`
  之后直接 `addPassesToEmitFile`，**从来不做任何 IR 优化**（等价 `-O0`）——
  循环不展开只是表象，LICM / instcombine / GVN 全都没跑。这是 SGEMM 只有峰值 5% 的主因。

  **分档而不是一刀切**：一开 O2，13 条 golden 形态断言立刻变红（`and`/`or`/`xor`
  被常量折叠），而数值 e2e 全过。故：

  - `coolicc` 默认 `-O0`（golden 形态测试直接调它，验证翻译层），新增 `-O0..-O3` 参数
  - `hacc` 端到端固定传 `-O2`（`run_device_stage`）

  **收益**：SGEMM tiled TILE=32 从 831 → 约 900–1080 GFLOPS（多次测量有波动）。

  **顺带清掉**：`build_coolicc_args()` 是从未被调用的死代码 —— 第一次改就改在它上面，
  跑起来毫无异常只是性能没变，靠 diff 中间产物才发现。已删除。

  用例 `e2e_hacc_opt_level_applied`：同一 `.cu` 分别走 hacc(-O2) 与 coolicc(-O0)，
  两份 PTX 必须不同。**脚本自包含**（自己生成两份产物）—— 第一版用 ctest DEPENDS 串两步，
  反向验证时不变红（DEPENDS 只保证顺序、不重跑依赖，比的是遗留文件）。

### Added

- **向量构造 `make_*`（P6 R5，C23）**：`make_float2/3/4`、`make_int2/3/4`、`make_uint3/4`
  由 `coolicc` 识别后**直接构造聚合值**（`insertelement` / `insertvalue`），**不是函数调用**
  —— 形态断言的判据就是「PTX 里不出现 `make_*` 符号」。
  S3 spike 关于「IL 保留 struct 返回值」的结论在此兑现：不需要 wmma 那种出参 ABI。

  **两个坑**：① `isAggregateType()` 对 LLVM **向量返回 false** —— M3.0 的类型映射里
  2/4 分量是 `<N x T>` 向量、3 分量才是 `{T,T,T}` struct，只认 aggregate 会误报
  「返回类型不是聚合类型」；② 该函数一开始 CCN 13 被门禁拦下，拆出 `build_aggregate`
  才降到门限内。

  **新发现的语言子集缺口**：`const float3 v = make_float3(...)` **编不过**，
  报「不支持的运算符」，去掉 `const` 即正常（标量 const 没问题，只有聚合/向量 + const
  触发）。错误信息误导，已记入 `docs/TODO.md` C16 表，用例暂时规避。

  用例 `make_vectors.cu`：8 个构造函数 × 逐分量断言（分量值互不相同，顺序写反必然被抓）+
  `sizeof` 断言锁住「3 分量无 padding」。**反向验证**：把落位的值反转 → 数值断言**红**、
  形态断言**仍绿**，印证「字段顺序错了也编得过，只有数值能抓」。`make check` 274/274。

- **设备端断言 `cool_assert(expr)`（C22）；`printf` 经实测**否决**为 Non-Goal**：
  断言失败即发射 PTX `trap; exit;`，host 侧 `coolDeviceSynchronize` 拿到
  `coolErrorLaunchFailure`(719)。**拿不到断言消息文本**，但保证「失败即报错、不静默错值」。

  **为什么不用 CUDA 的 `__assertfail` / `vprintf`（本轮最重要的实测）**：它们在 LLVM 19 里
  都不是 intrinsic，PTX 里只是 `.extern .func` + `call.uni`；而用 Driver API 直接加载这种
  PTX 时 —— `cuModuleLoadData` 成功、kernel **确实执行**（用标记值 777 排除「没跑」）、
  sync 无错，但 **`vprintf` 返回 0 且 stdout 无输出**，即**静默空桩**（CUDA 的 printf 依赖
  device runtime，驱动 JIT 只给符号占位）。先 `cuCtxSetLimit(PRINTF_FIFO_SIZE, 1MB)`
  （配置成功、读回 1048576）再调用**仍然无输出**，所以不是 FIFO 没开。
  → 支持 printf 只能自研输出通道（设备环形缓冲 + host 读回格式化），等于重造运行时，
  与本项目定位不符，**建议永久 Non-Goal**。材料在 `build/spike_printf/`。

  **两个实现细节**：① 宏不能用三目运算符（hacc 子集不含 `?:`），改用
  `do { if (!(expr)) { __cool_assert_fail(); } } while (0)`；② 断言失败后 context 进入
  **粘性错误**状态、后续操作全废（与 CUDA 一致），用例把失败段放最后。

  **反向验证**：映射从 `llvm.trap` 换成 `llvm.nvvm.barrier0`（模拟「假保险丝」）→
  e2e 打印「断言失败却报成功 —— 静默错值，最坏情况」**变红**，形态断言
  （要求 `trap;` 且不得出现 `__assertfail`）同时变红。`make check` 269/269。

- **动态共享内存（`extern __shared__ T s[]`，C21）**：`coolicc` 把 file-scope 的
  `extern __shared__ T s[]` 发射成 `addrspace(3)` 的**外部**全局、类型 `[0 x T]`；
  实际字节数由启动参数 `sharedMem`（`<<<grid, block, sharedMem>>>` 的第三个）决定。
  它和内核内静态 `__shared__` 共用同一张「变量 → 地址」表，所以下标翻译零改动。

  两处必须改的判断：① 数组→指针退化时对**不完整数组**直接返回地址（首元素地址即数组
  起始地址），否则会撞 `map_type` 的「不支持不完整数组类型」；② file-scope 检查里动态
  共享内存必须**先于**「静态 `__shared__` 不许放文件作用域」的判断，否则这个合法写法
  会被当成非法。

  **一条被实测推翻的直觉（值得记）**：原以为 IR 用 `[1 x T]` 而不是 `[0 x T]` 会把共享
  内存大小锁死、导致越界静默错值。反向验证证明**不会** —— `.extern` 本身已表达「大小由
  启动参数定」，方括号只是声明文本：改成 `[1 x T]` 后 PTX 变成 `.b8 s_dyn[4]`，而 e2e
  仍然全绿，**只有形态断言变红**。因此 `[0 x T]` 的理由是「让意图在 PTX 里可见」，
  形态断言是这条意图的唯一防线，不能拿它替代数值断言。

  用例 `dynamic_shared.cu`：同一份 kernel 用 n=64 / n=128 两种 `sharedMem` 各跑一次、
  逐元素验证逆序结果 —— 这才证明长度是**运行期**决定的。`make check` 264/264。

- **诊断：`extern __shared__` 不再被误报成「变量未声明」（C20）**：此前
  `extern __shared__ int s[];` 会在内核体**使用处**报
  「引用了未声明的变量（仅支持参数与函数内局部变量）」——行号与文案都指向
  「变量名拼错了」，与真实成因（动态共享内存尚未支持）无关。

  根因比表面深一层：file-scope `__shared__` 本来就有专条诊断，但它只查 variable 上的
  attributes；实测这种写法的 `cool_shared` 挂在**数组 element_type 的 typeref 包装**上
  （`variable.type → tk_array → element_type → tk_typeref(for_type_attributes)`），
  于是漏判、继续往下翻译，最后落到兜底文案。现在属性**沿类型链查找**（限深 4 层），
  并单独识别「`__shared__` + 元素个数 0」为动态共享内存，给出指向**声明行**的专指提示
  （含替代写法与落地计划位置）。

  兜底文案也从「引用了未声明的变量」改为枚举当前真实支持的变量类别
  （参数 / 函数内局部变量 / 文件作用域 `__device__`·`__constant__`）。

  用例 `diag_dynamic_shared`（位置指向声明行）+ `diag_dynamic_shared_hint`（文案必须走专指诊断）。
  **反向验证**：把属性查找退回「只看 variable」→ 位置与文案断言双双变红。`make check` 261/261。

- **warp 原语九条全部落地（`__shfl_{idx,up,down,xor}_sync` / `__ballot`·`__any`·`__all_sync` /
  `__syncwarp` / `__activemask`，C19）**：`coolicc` 的 `try_translate_warp_call`
  映射到 `llvm.nvvm.shfl.sync.{idx,up,down,bfly}.{i32,f32}`、`llvm.nvvm.vote.{ballot,any,all}.sync`、
  `llvm.nvvm.bar.warp.sync`、`llvm.nvvm.activemask`。按**实参类型**选后缀
  （`int`/`unsigned` → `i32`，`float` → `f32`）；`double`/`long long` 无 64 位 shfl intrinsic，
  故明确报错（不静默错值）。
  分派链用「分组 if」而**不是**一个大 switch：9 个 case 会把圈复杂度直接顶过门限。

  **本轮唯一的实质 bug，且踩了两次（值得记住）**：PTX `shfl.sync.*.b32` 的第 4 个操作数 `c`
  是 **clamp**，**方向随模式而变** —— `.down` / `.idx` / `.bfly` 用**段上界 31**，
  `.up` 用**段下界 0**。① 最初把 down 按「宽度 32」传：位域溢出、段退化成一个 lane，
  每个 lane 拿回自己的值（`sum = v × 2^5`）；② 铺开时 up 沿用 down 的 31，同样退化成
  「返回自身」。**两次 PTX 形态都完全正常**，只有数值断言能抓 —— 与 `__ldg` 那次一起，
  成为「数值 + 形态」双档必须并存的最强实证。

  用例 `tests/golden/e2e/warp_shfl.cu`：32 lane 归约（lane0 精确 528，逐 lane 期望由 host
  模拟同一棵归约树得出）、idx/up/xor 三种形态逐 lane 比对、vote 系与 activemask、
  错误 delta 必须给出不同值（区分力）。形态断言要求九条指令**全部**出现且 PTX 里
  **没有** `.extern .func`。
  反向验证两次：把 `.down` 注入成 `.up` → 数值与形态双红；把 `any`/`all` 互换 →
  数值精准红（前提是用例让两者用**同一个谓词**，否则互换抓不到）。`make check` 259/259。

- **成员左值（`v.x = ...` / `out4[i].x = ...` / `p->f = ...`，C18）**：赋值左边不再只认
  变量与 `*p`。实现上没有另写一套左值逻辑，而是把「成员访问」统一成**成员地址**
  （`try_translate_member_address`）：右值 = 地址 + load，左值 = 地址直接交给
  `translate_assign` / 复合赋值 / 取址，这些通路一行未改。基可以是变量、下标、
  解引用或嵌套成员。
  向量类型（`float4` → `<4 x float>`）走 GEP 的**第二个下标**取元素地址
  （LLVM 允许对向量类型做 GEP，实测直接落成 `st.f32 [%rd1+8]`），因此不需要
  `load`/`insertelement` 那套读-改-写。
  `p->f` 在 IL 里是 `eok_points_to_field`（基是指针**值**，成员索引在 pointee 上查），
  与 `x.f` 归为同一类，差别仅在基怎么求。
  用例：`ldg.cu` 向量段改为成员左值写法，新增 `struct_member.cu`。
  反向验证：向量 GEP 两个下标写反 → 数值红、形态断言无反应（此类错误只有数值能抓）；
  箭头基退化成取地址 → 精确红在 `p->f` / `p->i`。
- **块级归约栅栏 `__syncthreads_count` / `_and` / `_or`（P6 R7）**：新增
  `try_translate_sync_red_call`，映射到 PTX `bar.red.{popc,and,or}` —— 一条指令完成
  「栅栏 + 块内归约」，比「shared + 两次 `__syncthreads` + 树形归约」少一次栅栏。

  **全仓唯一一处内联汇编**，原因是 **LLVM 19 没有对应的 NVVM intrinsic**：spike
  实测声明 `llvm.nvvm.bar.red.popc.u32` 后 llc 不认为它是 intrinsic，PTX 里生成
  `.extern .func` + `call.uni`，ptxas 阶段因符号未定义失败。改用 `llvm::InlineAsm`
  后一字不差发射 `bar.red.*`。

  **两个只在汇编期暴露的坑**（都已写进注释）：
  ① `bar.red` 是**三个**操作数 —— `d, a, c`，中间那个是参与线程数（`0` = 取启动
  配置的块大小）。只写两个会被 ptxas 判为 `Arguments mismatch`，而 PTX 文本看着
  完全正常、llc 也不报错；正确形态是拿 nvcc 生成同一语义的 PTX 对照出来的。
  ② 谓词操作数必须是 `.pred`，`.and/.or` 的结果也是谓词 → 用 `setp.ne.b32` 归一
  输入、`selp.b32` 转回 0/1。

  新增 `tests/golden/e2e/sync_red.cu`（128 线程 = 4 warp，跨 warp 才算数；数值断言
  覆盖 `count(tid%3==0)=43` / `count` 全中与全不中 / `and` 全真与部分真 / `or`
  部分真与全假）+ **三条 `bar.red` 形态断言同时命中**（这条形态断言正是否定
  「用 shared 模拟」的依据）。`make check` **252/252**、零 SKIP。

- **`__ldg` 向量重载（`float4` / `int4` / `uint4`）**：沿用标量路径——load 宽度由
  调用表达式的类型决定，`__ldg(&v4[i])` 直接是一条 `ld.global.nc.v4.f32`。
  golden 断言在原有 `cvta.to.global` + `ld.global.nc` 之外，**追加 `ld.global.nc.v4`**：
  证明是 128 位单次读，而不是被拆成 4 条标量读。

  **顺带发现一个语言子集缺口**：`out4[i].x = ...`（**成员左值**）会报
  「不支持的左值表达式」——已登记 TODO C16，用例因此改为「聚合整体赋值 + 成员只读」。

- **`roundf` / `rintf` / `fmaf`（数学内建补遗）**：`roundf` 是 CUDA 语义（.5 **远离零**），
  `rintf` 是 .5 **到偶数**，`fmaf` 与已有的 `__fmaf_rn` 同一件事。

  **这里差点埋一个静默错值**：`roundf` 直觉上该映射到 `cvt.rni`，但 spike 实测
  NVPTX 把 `llvm.rint`/`llvm.nearbyint` 都降到 `cvt.rni.f32.f32` —— 即 `.rni` 是
  rint 语义（.5 到偶数）。照直觉写，`roundf(2.5)` 会返回 2 而不是 3，编译、运行、
  自测全绿，**只有 .5 边界值能发现**。正确做法是 `llvm.round.f32`（展开成
  `copysign(0.5,x)+add.rn+cvt.rzi` 加两个边界 select，约 8 条指令，PTX 无单条
  ties-away 指令）。

  新增 `tests/golden/e2e/round_fma.cu`：输入**全部取 .5 边界**（0.5/1.5/2.5/-0.5/-1.5/-2.5），
  让 round / rint / trunc 三者两两可分；`fmaf` 另有一组「只有真 fma 才对」的数据
  （`fmaf(1+2^-23, 1-2^-23, -1) = -2^-46`，退化成先乘后加会得 0）。输入由主机传入而
  非字面量（字面量会被常量折叠，golden 断言空转）。形态断言：`fma.rn.f32` +
  `cvt.rni.f32.f32` + roundf 展开里的符号位掩码同时命中。

  **三项的反向验证都做了**（红 → 回滚 → 绿）：
  | 注入 | 结果 |
  | --- | --- |
  | `roundf` 改映射成 `llvm.rint.f32` | 数值 + 形态**双红**，报错点正是 0.5 / 2.5 / -0.5 / -2.5 |
  | `bar.red.and` ↔ `or` 互换 | 数值红（`and(tid==0)`/`or(tid==0)` 两条），形态仍绿 —— 说明两档断言各管一件事 |
  | 删掉 `!invariant.load` | 数值**全绿**、仅形态红（C15 结论在新向量路径上复现） |

- **`__ldg`：只读数据缓存加载（P6 R5 第二批）**：新增 `try_translate_ldg_call`，把
  `__ldg(&a[i])` 映射为 `ld.global.nc`（非相干只读缓存）。

  **两个条件缺一不可**（spike 实测，详见 TODO C15）：指针在 **global 地址空间** +
  带 `!invariant.load` metadata。load 类型直接取调用表达式的类型，
  **不需要**按指针类型另做重载分派 —— 这条推翻了立项时「`__ldg` 需要类型重载机制」
  的判断（那本是 warp 原语的阻塞点，现只剩地址空间一项）。

  新增 `tests/golden/e2e/ldg.cu`（数值 128 项断言）+ PTX 断言 `cvta.to.global` 与
  `ld.global.nc` 必须**同时**出现。`make check` **242/242**、零 SKIP。

  **反向验证暴露了一个重要事实**：删掉 `setMetadata` 后，PTX 退回 `ld.global.f32`，
  而 e2e 的**数值断言全部照常通过** —— 一个「根本没走只读缓存」的假实现，数值测试
  完全无感，**只有 PTX 形态断言能抓住**。这是「数值 + 形态」双档断言必须并存的实证，
  已写进代码注释。
  （另注：去掉 `addrspacecast` 则测不出差别 —— hacc 的指针参数本来就带 global 语义，
  该 cast 目前是 no-op，保留只为不依赖这个实现细节。）

- **设备内建第二批：整数位操作与核内计时（P6 R5 第一批）**：`il_to_llvm.cpp` 新增
  `try_translate_int_call`，把 `__popc` / `__clz` / `__ffs` / `__brev` / `clock()` / `clock64()`
  映射到 `llvm.ctpop.i32` / `ctlz` / `cttz` / `bitreverse` 与
  `llvm.nvvm.read.ptx.sreg.{clock,clock64}`。`__ffs` 按 CUDA 语义实现为 `cttz + 1`
  **并对 0 特判**（否则 `__ffs(0)` 静默返回 33，属「能编译、跑得动、数值错」）。

  新增 `tests/golden/e2e/int_builtins.cu`：12 项数值断言 + 3 项计时断言；PTX 侧断言
  `popc.b32` / `clz.b32` / `brev.b32` / `%clock` / `%clock64`（三条位操作要求**同时**出现）。

  **操作数一律走主机传入的 `seed`，不用字面量**：全常量时 LLVM 会把 intrinsic 常量折叠掉、
  PTX 里根本不出现指令，golden 断言就成空转 —— 首次实现正是这么踩的（断言当场变红才发现）。
  同理**不比较 `clock()` 与 `clock64()` 的差值大小**：实测同一区间 38 vs 7，两者读数刻度
  不保证可比，只各自断言「非零」。

  **反向验证**：去掉 `__ffs` 的 0 特判后，e2e 报 `__ffs(seed&1) = 0x21`（33），
  证明边界断言抓得住静默错值。`make check` **237/237**、零 SKIP。

  `__ldg` **本批不做**：需先 spike「NVPTX 如何生成 `ld.global.nc`」与「按实参类型重载」，
  两条不确定性叠在一起，不混进这一批。

- **模板 `__device__` 函数可用了（S2 T1）**：`template <typename T> __device__ T twice(T v)`
  现在能编能跑，隐式推导（`twice(x)`）与显式实参（`twice<int>(3)`）都支持，同文件多个实例共存。
  三个要点：

  1. **前提是 `coolfe++` 加 `--instantiate=used`**。默认行为下 EDG 把模板实例只写成**声明**
     （`function_def_number == 0`、`memory_region == 0`），coolicc 拿不到函数体，会在调用点
     按 KI-5 报「调用了只有声明、没有定义的设备函数」。这一点推翻了 S2 立项时「实例已是
     普通函数」的判断——那次摸底只比了签名、没看有没有 body。
  2. **模板原型靠两个 bit 识别**：`is_template_function` 对原型与实例**都为真**，必须再叠加
     `is_prototype_instantiation`（只有原型为真）。这条判定同时覆盖签名被指针藏住的
     模板 kernel 原型（`kt(T*)`），不需要签名嗅探。
  3. **同名唯一化**：device 函数按 LLVM 签名生成稳定名（`twice__float_float` /
     `twice__i32_i32`），不再依赖 LLVM 自动改名（`twice` / `twice1` 顺序敏感且不可读）。
     kernel 名不动——那是 `cuModuleGetFunction` 的外部契约。

  另外把「模板 kernel 原型」从**静默产出空 `.entry`**（只有 `ret`，按名调用等于空实现）
  改成：跳过发射 + 提示 `模板 kt 在本 TU 内未被实例化（无具体类型的调用），已跳过`。

  回归：`tests/golden/e2e/template_device.cu`（真机 64 元素）+ `device_template_instance_naming`
  （锁死实例命名）+ `device_template_kernel_prototype_{exit,message}`。
  **反向验证已做**：去掉 `--instantiate=used` 后 `e2e_hacc_template_device_build` 与
  `device_template_instance_naming` 双双变红（报「调用了只有声明、没有定义的设备函数 twice」）；
  把期望值改成 `5.0f * i` 后数值 63/64 不匹配。`make check` **231/231**、零 SKIP。

- **数学内建可用了（S2 T3）**：16 个 f32 内建全部映射到**单条 PTX 指令**，`--emit=ptx` 逐个
  核对过：`sqrtf`→`sqrt.rn.f32`、`fabsf`→`abs.f32`、`fminf`/`fmaxf`→`min`/`max.f32`、
  `floorf`/`ceilf`/`truncf`→`cvt.rmi`/`rpi`/`rzi`、`__fmaf_rn`→`fma.rn.f32`、
  `__fsqrt_rn`→`sqrt.rn.f32`、`__frcp_rn`→`rcp.rn.f32`、`rsqrtf`→`rsqrt.approx.f32`、
  `__fdividef`→`div.approx.f32`、`__expf`→`ex2.approx.f32`（实参先乘 log2 e）、
  `__logf`→`lg2.approx.f32`（结果乘 ln 2）、`__sinf`/`__cosf`→`sin`/`cos.approx.f32`。
  实现为 `try_translate_math_call`，插在调用分派链
  `atomic → wmma → **math** → 无参内建 → 自定义 __device__ 函数` 的第三位。

  **精度契约是显式的、且刻意保守**：只收录「能映射到单条精确指令」的，以及「名字本身
  即近似语义」的（`__expf` 等）。**需要 libdevice 精确实现的 `sinf`/`cosf`/`expf`/`logf`/
  `powf` 等一律不收录**——调用时明确报错并给出替代建议，绝不静默降级成 `.approx`。
  这与计划原文（「`sinf` 走 `sin.approx.f32`」）**有意不同**：`sinf` 与 `__sinf` 在 CUDA 里
  是两个精度档，把前者当后者用是悄悄降低精度，与本项目「宁可编不过、不要静默错值」的
  口径冲突。要精确版得接 libdevice，属独立工作量。

  回归：`tests/golden/e2e/math_builtins.cu`（精确档 `==`、近似档容差 1e-4，另有一档在
  非平凡点验证 approx 真的在算）+ `tests/golden/negative/unsupported_math.cu`（`sinf` 必须
  报 libdevice 错）。**反向验证已做**：把 `kLog2E` 改成 1.0，用例报
  `__expf(1) = 2, want 2.71828175` 变红。

- **`__launch_bounds__` 可用了（S2 T4）**：此前**直接编不过**（不是静默忽略）——CUDA 限定符靠
  coolrt 头里的宏转成 EDG 属性（`__global__` → `__attribute__((cool_global))`），而
  `__launch_bounds__` 没有任何定义，于是 `void __launch_bounds__(256, 4) k(...)` 被当成
  「`void` 类型的变量声明」，coolfe++ 报 `incomplete type "void" is not allowed` + `expected a ";"`。
  修复落在 coolrt 侧（补 `#define __launch_bounds__(...)`，见该仓 CHANGELOG）；hacc 侧新增 e2e
  `tests/golden/e2e/launch_bounds.cu`：单参 / 双参两种形态、真机数值校验，无设备返回 77 SKIP。
  **反向验证已做**：临时去掉该宏，用例在**编译阶段**失败（exit=1），而不是静默跑错。
  不映射到 PTX `.maxntid` / `.minnctapersm`（`-O0`、不做寄存器压力优化，映射无收益），
  即「接受但完全忽略，无优化效果」。

- **S2 计划文档与现状摸底**（[docs/s2-plan.md](docs/s2-plan.md)）：把 ADR 0004 的 S2 三块按
  实测拆开排期，而不是当整体做。关键实测结论：**模板 `__device__` 函数的实例化 EDG 已经做完了**
  ——`twice<float>` / `twice<int>` 在 IL 里就是普通函数（`float(float)` / `int(int)`），
  现有管线本就能翻；真正卡住的只有**模板原型**（参数类型 `tk_template_param`=15，撞
  `map_type` 的 default 分支），外加三个同名 routine 的 LLVM 命名冲突。
  另两项：数学内建（`sqrtf`/`fabsf`/`__fmaf`）在 `hacc/src` 里**零处理**；模板 kernel 的
  `kt<float><<<...>>>` 在**前端改写**阶段就报「`<<<` 前未找到内核名」。
  据此结论：T1（模板 device 函数）、T3（数学内建）值得做，T2（模板 kernel）建议缓或砍。

- **递归设备函数的现状锁定（C11 余项）**：排查发现原 TODO 的断言「`ptxas` 会拒绝递归、
  应在前端拦截」**不成立** —— hacc 不做内联，`__device__` 在 PTX 里是真 `.func` + `call.uni`，
  sm_89 的硬件调用栈能执行，浅递归结果正确。**因此不加拦截**（拦掉等于禁掉有效用法）。
  真正的限制是**深度**：默认 per-thread 调用栈 1 KiB → 实测 30 层正确、50 层起
  `coolDeviceSynchronize` 返回 999 且结果槽位保持初值（静默错值）。调大需
  `cuCtxSetLimit(CU_LIMIT_STACK_SIZE=0x00, …)`（64 KiB 后 n=200 通过），coolrt 尚未封装。
  细节见 known-issues **KI-4**。新增 `tests/golden/e2e/recursion.cu` 锁定两条性质：
  浅递归必须算对；深递归「要么对、要么报错」，**绝不允许 sync_er=0 却是错值**。

- **多 `.cu` 一次编译（多 TU，C3）**：`hacc a.cu b.cu -o prog` —— 每个 `.cu` 独立走
  「前端 → PTX → 桩」，最后一次性主机编译链接成一个可执行文件。此前 `PipelineOptions`
  只有单个 `input_path`，多个位置参数会互相覆盖（最后一个生效），等于静默丢文件。

  - 每个 TU 派生一份 opts 副本、只改 `input_path`，于是 `<stem>.hacc.*` 的路径推导天然按
    TU 分开；桩逐 TU 生成，链接只做一次。
  - **两条限制都会显式报错**：① 只支持 `--emit=exe`（ptx/il/host 的产物是每文件一份，
    一个 `-o` 表达不了）；② 输入不能同名（中间产物按 `<stem>` 命名会互相覆盖）。
  - **设备侧限制不变**（ADR 0007）：每 TU 一个 module，内核只能在自己那个 TU 启动；
    跨 TU 启动内核需要链接期合并设备映像（RDC 级），一期不做。用法是「设备代码按 TU 分组、
    主机侧用普通 C++ 函数互调」。
  - 真机验证 `multiTU OK: A=11 B=22`（两个 module 各自载入），另有两条负向用例锁住报错行为。

- **GPU 用例的跳过机制（C4）**：此前所有 e2e 在拿不到设备时返回 77，ctest 记 SKIP ——
  于是 `nvidia_uvm` 未加载这类**真故障**和「这台机器没 GPU」表现一样，都是「没失败」。
  现在拆开：

  - 新增 `tests/golden/e2e/gpu_state.cu`：枚举到设备 → 0；**有 `/dev/nvidia0` 却枚举不到
    设备 → 1（FAIL，不再是 SKIP）**；连设备节点都没有 → 77（SKIP）+ 醒目 WARNING。
    判定用「设备节点在不在」而非错误码：cuInit 失败返回 999，与「压根没卡」未必能靠错误码
    区分，而 `/dev/nvidia0` 由驱动注入、与 uvm 是否加载无关，是更硬的事实。
  - 三条分支都有回归用例：`e2e_hacc_gpu_state`（真实探测）、`..._no_device` 与 `..._init_fail`
    （用 `HACC_GPU_STATE_FAULT=n|i` 注入）。**真机故障不可按需制造，所以要能注入** ——
    否则这两条分支等于没测过。
  - `make check` 末尾汇总：出现 SKIP 时打印 `⚠ N 个测试被 SKIP —— 「全部通过」不含这些用例`
    并给出 uvm 排查命令；新增 **`make check-strict`**（SKIP 即失败），供有 GPU 的本机复验。
    本项目不设 CI（见 C5 决策），质量门只在本地跑。
    实测：临时把一条自测改成真 SKIP → `make check` 正确警告、`make check-strict` 正确失败。

- **MMA / Tensor Core 的编译路径（C12 的 A1 + A2）**：`cool_wmma_*` 五条内建
  （load.a / load.b / load.c / mma / store.d）→ `llvm.nvvm.wmma.m16n16k16.*`，
  PTX 产出 5 条 `wmma.*` 指令，`ptxas -arch=sm_80` 汇编通过（cubin 3624 B，
  与 A0 spike 的 `-O2` 产物同尺寸）。

  **ABI 选「出参」而非值返回**：`void cool_wmma_load_a_row(frag_a* f, const void* p)`。
  值返回要求「多返回值 struct intrinsic 的 SSA 管道」（`insertvalue` 组装），而内建映射
  此前只支持「无参 + void」—— 两个缺口叠在一起风险更高；出参只需聚合 `call` + `store`
  + 常量下标 `extractvalue`，复用既有通路，且不需要 `insertvalue` 通道。

  **intrinsic 类型必须写死，不能从用户类型推导**：hacc 眼中的 fragment 是
  `{[8 x i32]}` / `{[8 x float]}`，而 intrinsic 声明是 `{<2 x half> × 8}` / `{float × 8}`
  —— 不同型、只是 **32 字节布局兼容**。LLVM verifier 会拒掉类型不符的 intrinsic 声明
  （`Intrinsic has incorrect return type`），但 opaque pointer 下 `store` / `load`
  不要求指针元素类型一致，这条通路才成立。

  **coolrt 的 fragment 用 `unsigned int[8]` / `float[8]` 占位，而非 `unsigned short[16]`**：
  两者都是 32 字节，但后者对齐只有 2，而 hacc 生成的聚合值对齐是 4。hacc 目前**不读**
  类型的 `aligned` 属性（会丢弃），局部变量的对齐取自字段类型 —— align 2 的槽位存
  align 4 的值属未定义行为，且只在真机数值上暴露。

  测试 `tests/golden/e2e/wmma.cu`：新增脚本 `tests/scripts/check_ptx_patterns.sh`
  逐条断言 5 条 `wmma.*` 指纹（缺哪条就打印哪条，而不是「某个 grep 挂了」），
  再叠一层 `ptxas` 汇编 —— `llc` **不校验** intrinsic 名，拼错照样出 PTX，
  只有 `ptxas` 会报。

  **数值验证（A4）** `tests/golden/e2e/wmma_e2e.cu`：单 warp（1 block × 32 线程）跑
  `D = A×B + C`（m16n16k16，A row-major / B col-major，f32 累加），与 CPU 参考逐元素比对。
  **矩阵元素只用 2 的幂**（1 / 0.5 / -1 / 2）：f16 内精确、乘积与累加在 f32 也无舍入，
  于是容差能收到 1e-6 相对 —— 若用「随便的精度友好值」，A/B 传反这类结构性错误会被
  容差吃掉。实测 `worst abs diff = 0`（完全一致）。

  **反向验证过（这步比「跑绿」重要）**：把 A/B 传反（用强制转换绕过 C 层类型检查，
  模拟 hacc 内部顺序错）→ **192/256 元素不匹配、worst diff 30** → 测试变红。
  因为 mma 的 24 个实参同型（`Intrinsic<D.regs, A.regs ++ B.regs ++ C.regs>`），
  传错顺序**编得过**、只有数值错，「e2e 绿」本身不构成证据，得先证明它能红。

  **踩到一个坑**：`.cu` 里 include `<math.h>` 会被 EDG 的 `--g++` 模式解析到 libstdc++ 的
  `/usr/include/c++/14/math.h`（转发 `<cmath>`）→ 拉进 `c++config.h` → 成片
  `__has_builtin(...)` 报 21 个错。与已知的 `<cstdio>` 属同一类坑，`math.h` 同样中招；
  本处改用自写的 `abs_d`。

  `make check` **205/205**、零 SKIP（本机 RTX 4060，`nvidia_uvm` 已加载）。

  范围与取舍见 **[ADR 0008](docs/adr/0008-tensor-core-subset.md)**；
  三条红线的「静默出错」现状与其修复优先级记为 **[KI-3](docs/known-issues.md)**。

- **短路 `&&` / `||` 与指针复合赋值 `p += i` / `p -= i`（C11 前半）**：此前 `&&` / `||`
  直接撞「不支持的运算符」——连 `if (a && b)` 都编译不过；`p += i` 同样缺失，
  循环里推进指针只能改写 `p = p + i`。

  **先 spike 再动手**（两个节点的实际形态没把握）：EDG 把 `&&` / `||` 保留为独立节点
  `eok_land` / `eok_lor`、**不**降级成 goto + label，所以短路必须由后端实现；
  `p += i` 则是专用节点 `eok_padd_assign` / `eok_psubtract_assign`（带
  `returns_lvalue_instead_of_usual_rvalue`），**不是** `eok_add_assign`。
  注意 `eok_land` 与位运算的 `eok_and` 只差一个字母。

  **短路不是优化差异而是语义**：直译成 `to_i1(a) & to_i1(b)` 会让右值的副作用
  （函数调用、原子操作、自增）无条件执行。实现为条件分支 + PHI——`lhs_end` 依据
  `lhs` 跳到 `rhs_bb` 或 `merge_bb`，`merge_bb` 的 phi 取「短路常量」与「rhs 结果」。
  嵌套（`a && b && c`）时内层会再建块，故 rhs 的**结束块现取** `GetInsertBlock()`
  而不是写死预建块 —— 否则 br 落在错误的块，LLVM 支配性检查会拒绝。

  指针步进抽出 `emit_pointer_step`（索引转 i64、`psubtract` 取负、按 pointee 缩放 GEP），
  由二元算术与指针复合赋值共用；`emit_pointer_arith` 相应收缩为「判定哪侧是指针」，
  消除了两份 GEP 逻辑。

  测试 `tests/golden/e2e/logical_ptr.cu`：短路断言同时看**副作用计数**（`c1` / `c2`
  必须为 0）与 PTX 指纹（`@%p bra` 谓词跳转；另加一条「**不得**出现 `and.b32`」防止
  退化成按位与）。两处刻意的写法：
  - 左侧操作数由主机传入而非字面量 —— `const int z = 0` 会被常量折叠，短路分支与
    副作用整段消失，断言就成了空转（B9-2 踩过同样的坑）；
  - 指针步长用运行时参数 —— 常量步长会被折叠进 `st` 的立即数位移（`[%rd+4]`），
    `mul.wide` / `add.s64` 断言随即失效（首版即因此失败，改成运行时步长才稳定）。
  `make check` **199/199**、零 SKIP。

- **复合赋值 `+= -= *= /= %=` `<<= >>= &= |= ^=` 与逻辑非 `!`（TODO B9-2）**：
  此前这两类语法都编译不过，且失败信息都是「不支持的运算符」，从错误里分不出是哪一项。

  **先 spike 再动手**，因为「EDG 会不会把 `a += 1` 降级成 `a = a + 1`」是未知的。
  实测答案是**不会** —— IL 里保留 `eok_add_assign` / `eok_or_assign` 等节点。
  同一份 IL 还暴露了两件原先没料到的：
  - 逻辑非在 IL 里是 `eok_not(eok_bool_cast(x))`，而 `eok_bool_cast` 完全没处理；
  - `bool` 不是独立类型 kind，而是 `int_kind=char` + `bool_type=TRUE`，映射为 i8
    （所以类型系统不用改，只是取反后要把 i1 扩回 i8）。

  **逻辑非的旧实现是错的**：`eok_not` 落到 `translate_unary` 的 `default` 分支走
  `CreateNot`（按位取反），于是 `!0` 得 -1、`!5` 得 -6 —— 对任意非零输入恒为非零，
  与逻辑非正好相反。它一直没暴露，是因为 `!x` 前面总套着不被识别的 `eok_bool_cast`，
  编译先失败了，根本走不到 `eok_not`。现在两者合成 `emit_logical_or_bool`：
  先 `to_i1` 归一再按需取反，最后扩回目标类型。

  **复合赋值**不展开成 `a = a op b`，而是「地址求值一次 → load → 运算 → store」，
  这样 `p[i++] += 1` 这类带副作用的左值不会被算两次。基础算子映射拆成
  算术/位运算两个小函数 —— 合成一个大 switch 是 10 case + default，CCN 会到 11。

  测试 `tests/golden/e2e/compound_assign.cu`：21 项数值断言 + 4 条 PTX 断言
  （`and` / `or` / `xor` / `shr.s32`）。两处刻意的选择：
  - PTX 只断言不容易被优化改写的四条。`b <<= 2` 会被 LLVM 化成 `add b, b`、
    `a /= 4` 会被化成移位，硬断言 shl/div/rem 是误报而不是发现 bug。
  - 中间结果全部写进 `out[]`。spike 时就吃过亏：`a + ~a` 恒等于 -1，LLVM 把整个
    kernel 折叠成一条 `mov -1`，PTX 里连一条算术指令都没有 —— 若只断言最终值，
    测试看起来全绿，实际什么也没验证。
  `make check` **191/191**。

  仍未覆盖：指针复合赋值（`p += i`，`eok_padd_assign`）与 `&&` / `||`（`eok_land` / `eok_lor`）。

- **位运算符 `<<` `>>` `&` `|` `^` `~`（TODO B9）**：`il_to_llvm` 新增 `OpClass::Bitwise`
  分派，`eok_and` / `eok_or` / `eok_xor` / `eok_shiftl` / `eok_shiftr` 落 LLVM
  `and` / `or` / `xor` / `shl` / `ashr|lshr`，一元 `~`（`eok_complement`）落 `CreateNot`。
  **右移按符号性分派**：有符号 `ashr`（保留符号位）、无符号 `lshr`（补零）；
  左移与三个按位算子不分符号。浮点操作数直接报错，与 C 一致，不做隐式截断。

  踩到的第一件事是**枚举名猜错了**：EDG 里是 `eok_and` / `eok_or` / `eok_xor` /
  `eok_shiftl` / `eok_shiftr` / `eok_complement`，不是我以为的
  `eok_bitand` / `eok_shl` / `eok_compl`。在 `il_def.h` 里查实后才动手。

  顺带把 `classify_operator` 里那串 `||`（判断一元运算符）抽成 `is_unary_operator()` ——
  直接加 `Bitwise` 分支会把它顶到 CCN 11，超过门限 10，`make check` 会拦。

  测试 `tests/golden/e2e/bitwise.cu`：16 项数值断言覆盖字面量/变量两条路径、
  有符号与无符号右移的区分（同一 bit 模式 `0xFFFFFFF0`，算术得 -4、逻辑得 `0x3FFFFFFC`）、
  以及 `t & 0x1F`、`(1<<3)|(1<<5)` 这类 warp 代码的典型组合；
  另有 6 条 PTX 指令断言（`and.b32` / `or.b32` / `xor.b32` / `shl.b32` / `shr.s32` / `shr.u32`）。
  两处测试写法上的坑：`or\.b32` 会命中 `xor.b32` 的子串，必须加边界写 `(^|[^x])or\.b32`；
  变量若全是常量，常量折叠后 PTX 里根本不出指令，断言就成了空转 —— 故一律掺入 `threadIdx.x`。
  `make check` **183/183**。

  这同时解除了 coolrt P5.3（warp 原语）与 P5.1（`atomicOr(&f, 1u << tid)`）的硬前置。

- **coolrt P5.1：`atomicAnd` / `atomicOr` / `atomicXor` 映射**：coolrt 的 `device_builtins.h`
  新增 6 个声明（`int*` + `unsigned int*` × 三个算子），hacc 侧补上对应映射 ——
  `AtomicOp` 加 `And`/`Or`/`Xor`、`kAtomicBuiltins[]` 加三项，落
  `atom.global.{and,or,xor}.b32`（位运算不分符号，PTX 均为 `.b32`，重载只为对齐 CUDA 签名）。
  `integer_atomic_bin_op` 借这次重构：与符号性无关的算子改为**查表**，只有 Min/Max 仍按符号分派。
  原先逐个加 case 会把它顶到 **CCN 12**（门限 10，`make check` 直接失败），改完回到安全区间，
  且以后再加原子算子不再让复杂度线性增长。
  测试：`atomics.cu` 增竞争段（`0 OR 2` ×128 = 2、`0xFFFFFFFF AND 0xFF` ×128 = 0xFF ——
  误实现成 ADD/AND/XOR 都会立刻露出来）与单线程段（三算子各验旧值 + 结果），
  CMake 加三条 PTX 断言。`make check` **173/173**、零 SKIP。
  **顺带发现**：写测试时才意识到 `<<` / `~` 等**位运算符整体未支持**（用例因此改用常量），
  已记为 [TODO B9](docs/TODO.md)。

- **M4.7 S1 收尾：`cool*` 内存/流 API 混用验证**：ADR 0004 §S1 最后一项「主机侧与 coolrt `cool*`
  内存/流 API 混用」此前**只有机制、没有覆盖** —— `<<<grid, block, sharedMem, stream>>>` 的四参数
  形式在 `launch_rewrite` 里早已支持（第 4 参缺省 `nullptr`），`haccLaunch` 也会透传给
  `coolLaunchKernel(..., smem, stream)`，但 samples/e2e 里没有任何 stream 用例，属于「实现了但没人验证」。
  新增 `samples/stream_launch.cu`：默认流与自定义流交替启动同一内核、`coolStreamSynchronize` 同步、
  流句柄复用，并与 `coolMalloc` / `coolMemcpy`（同步拷贝）混用。纳入「示例不腐化」回归
  （`sample_stream_launch_build` / `_run`）。`make check` **170/170**、零 SKIP。
  至此 ADR 0004 §S1 的四项（fence / 原子 / `__restrict__` + 地址空间 / cool* 混用）全部有实现且有覆盖。

- **M5.4 自定义 `__device__` 函数调用**：内核里终于可以调用自己写的设备函数（此前一律 fail loud）。
  路线选**发射独立设备函数**而非内联展开：`build_kernel` 拆成 `declare_routine`（只建 Function）+
  `define_routine_body`（填 body），新增 `emit_all_routines` 分三遍 —— 先声明全部设备函数、
  再逐个填 body、最后建内核。**分遍是必需的**：设备函数之间可能前向/相互调用
  （golden 里 `user` 调用定义在其后的 `forward_use`），只有先有全部声明，`eok_call` 才解析得到目标。
  PTX 产出标准 `.func` + `call.uni`（callseq 走 `.param` 空间，指针参数是 `.param .b64`）。
  配套改动：`stmt_return` 支持返回值（此前只有 `CreateRetVoid`，非 void 设备函数会生成非法 IR）；
  非 void 函数缺省 `return` 时补返回零值而不是崩溃。
  测试：`golden_frontend_device_call` + `golden_device_il_to_ptx_device_call{_func,_forward,_callseq,_void_ptr}`
  + `e2e_hacc_device_call_run`（真机：`add2→scale3` 链得 `(i+1)*3`、void 函数经指针参数写 777，
  输出 `deviceCall OK`）。`make check` **168/168**、零 SKIP。

- **M5.3 内核 `switch`**：case 标签在 EDG IL 里是 `stmk_switch_case` 语句（其后同链语句即该 case 的 body），
  所以「顺序执行」天然就是 C 的 fallthrough 语义，不需要单独处理。实现分三步：
  ① `translate_switch` 为 `descr->cases` 里每个 entry 预建基本块（`KernelContext::case_blocks`，
  key 是 case-entry 实体指针，保证比较链与 body 找到同一块）；
  ② `emit_switch_dispatch` 生成比较链（`icmp eq` 依次比较，最后一跳落到 default 块或 end）；
  ③ 翻译 body，`translate_switch_case` 把插入点切到对应块。
  无 default 时 fallback 直接落 end；`case_value` 与选择表达式类型不一致时 fail loud（不做隐式转换）。
  比较链拆成独立函数是为了守住 CCN 门禁（`translate_switch` 保持 ≤10）。
  测试：`golden_frontend_switch_dispatch` + `golden_device_il_to_ptx_switch_dispatch{_basic,_fallthrough,_no_default,_cmp}`
  + `e2e_hacc_switch_runtime_run`（真机：case 1/2 共用 body 都得 20、case 3 故意不 break 得 3+40=43、
  `i >= 5` 落 default 得 99，输出 `switchDispatch OK`）。`make check` **160/160**、零 SKIP。
  **边界前移**：`diag_unsupported_switch` 随实现删除 —— 至此再无「语句种类」层面的负向用例
  （剩余 range-for / asm / coroutine 属罕见构造，见 `docs/TODO.md` C9）。

- **M5.2 内核 `break` / `continue`**：EDG 把它们降成 `stmk_goto` + `stmk_label` 一对语句（实测：
  `k_for_break` 的 IL 里两者通过 `label` 实体指针互指），因此新增 `KernelContext::labels`
  （label 实体 → LLVM `BasicBlock`）按需建块 —— 谁先出现谁建、另一边查同一张表，
  前向跳转（`break` 跳到循环之后的 label）与后向跳转都成立。`translate_goto` / `translate_label`
  均尊重 `block_terminated()`：已 `return` 的块不再补 `br`。
  **正确性关键在 `continue`**：它必须跳到 **increment 块**而不是循环头，否则 `i` 不递增 → 死循环。
  PTX 实测 `@%p2 bra $L__BB1_4`，而 `BB1_4` 正是 `add.s32 %r6, %r6, %r5`（increment）。
  测试：`golden_frontend_loop_control` + `golden_device_il_to_ptx_loop_control{_break,_while,_continue}`
  （continue 以 `setp.eq.s32` 作指纹，另两个内核用 `ge` / `gt`）+ `e2e_hacc_loop_break_continue_run`
  （真机：`break` 只写 0..3、`continue` 跳过 4，输出 `loopCtrl OK`；若 continue 跳错位置，测试会挂死
  而非误判通过）。`make check` **153/153**、零 SKIP。
  **边界前移**：`diag_unsupported_break` 随实现删除；`switch` 仍是边界（`diag_unsupported_switch` 保留）。

- **M5.1 内核循环（`while` / `for` / `do-while`）**：补齐 ADR 0004 §S0 承诺的「控制流」里最硬的缺口 ——
  此前 `translate_statement` 只覆盖 `block/expr/decl/init/if/return/empty`，**内核体内无法写任何循环**
  （9 个 samples 的 `for` 全在主机侧 `main()`，由 g++ 编译；`atomic_reduce` 靠 `threadIdx.x` 直接算绕开 stride 循环）。
  按 EDG IL 的三种语句种类分别降级：`stmk_while`（cond→body→cond）、`stmk_for`
  （init→cond→body→inc→cond，init/increment 在 `variant.for_loop.extra_info`）、`stmk_end_test_while`（do-while，body→cond）。
  顺带修掉两处隐患：① `for (;;)` 的 `expr` 为 NULL 时按恒真处理；② 新增 `block_terminated()` 守卫 ——
  分支/循环体里出现 `return` 后不再补 `br`，否则生成「终结指令后接指令」的非法 IR（`translate_if` 同样受益）。
  **`translate_statement` 改为查表分派**（`kStmtTable`）：新增语句种类只改表一行，dispatch 的 CCN 不再随种类上涨
  （此前加 3 个 case 就顶破 CCN 10 门禁，而按 clean-code 该用数据结构消分支，不该加白名单）。
  测试：`golden_frontend_loop_forms` + `golden_device_il_to_ptx_loop_forms{_while,_for,_do,_branch}`
  （PTX 断言三入口 + `bra.uni` 回跳）+ `e2e_hacc_loop_stride_run`（N=1024 > 128 线程，真机每线程迭代 8 次，
  输出 `loopStride OK`）。`make check` **147/147**、零 SKIP。
  **边界前移**：`diag_unsupported_while` 随功能实现删除（while 不再是不支持项，正向覆盖由 loop_forms 承担）；
  新增 `diag_unsupported_break` 钉住新边界 —— `break` / `continue` 被 EDG 降为 `stmk_goto` + `stmk_label`，
  仍需 label→基本块映射，暂不支持（诊断位置也因此从 kernel 声明行前移到 `for` 语句行）。

- **B5 `dim3` 归属定稿 + CUDA 风格构造**：`dim3` 由 coolrt 公开头（`cool_types.h`）唯一提供，
  hacc 的 `hacc_runtime.h` **只消费不定义**——显式 `#include <cool/cool_types.h>` 声明依赖
  （此前是靠 `cool_runtime_api.h` 间接拿到），并加 `static_assert(std::is_trivially_copyable<dim3>)`
  锁住 `coolLaunchKernel` 按值传参的前提。另立同义类型会破坏 C ABI / ODR 一致性，故明确排除。
  coolrt 侧同步给 `dim3` 补了 CUDA 同款 `dim3(x, y, z)` 构造函数（默认各维为 1），用户可按
  CUDA 习惯写 `dim3 block(256)` / `dim3 grid((n + 255) / 256)`；ABI 不变（12 字节、对齐 4、
  可平凡复制），C 下仍是纯聚合 struct。
  `to_dim3` 保持 `dim3{v, 1, 1}` 花括号写法：对「带/不带构造函数」两版 coolrt 头都成立。
  新增 `tests/golden/e2e/dim3_ctor.cu` + `e2e_hacc_dim3_ctor_build` / `_run`
  （真机输出 `dim3Ctor OK`，同时校验设备侧 dim3 仍按 12 字节聚合传参）；`make check` **139/139**。
  顺带修正 `docs/m2-host-path-plan.md` §8.4 里「dim3 无构造函数」的过时表述。

- **B7 产物集与命名（`--emit` / `-keep` / `--keep-dir`）**：中间产物命名定稿，对齐 nvcc 的
  产物角色（plan §6.3）：`<stem>.hacc.il`（EDG IL）· `<stem>.hacc.cpp`（前端 host 源，
  **不再被桩覆盖**）· `<stem>.hacc.stub.cpp`（主机桩）· `<stem>.hacc.gen.cpp`（桩 + host，
  主机编译的实际输入）· `<stem>.ptx`（设备映像）。文件名基于输入 stem（同 nvcc，与 `-o` 无关）。
  行为：成功时默认删除中间产物、`-keep`（`--keep`）保留并列出；**失败时始终保留并列出**
  （便于定位断在哪一阶段）；`--keep-dir <d>` 指定目录（默认当前工作目录）。
  `--emit=` 改为统一解析，未知值明确报错（`可选：exe / ptx / il / host`），不再落到
  「未知选项」这一模糊提示。
  **修复**：此前拼桩是就地覆盖 `<stem>.hacc.cpp`，`-keep` 看不到前端原始输出（与 nvcc 的
  `.cudafe1.cpp` + `.cudafe1.stub.c` 分离保存不一致）。
  顺带把 `take_value_option` 的「`--flag=value` / `--flag value`」抽成 `take_prefixed_value`，
  CCN 由 11 降回 7（过掉 lint 门禁，也避免每加一个选项就多两个分支）。
  新增 11 个测试：`cli_keep_*`、`cli_default_clean_*`、`cli_failure_keep_*`
  （含 stderr 清单断言）、`cli_emit_ptx_keep_*`、`cli_emit_unknown_*`（退出码与消息分开验，
  因为 `WILL_FAIL` 与 `PASS_REGULAR_EXPRESSION` 会互相翻转）；`make check` **137/137**。

- **B8 主机编译器可选（`--host-cxx`）**：主机编译阶段不再硬编码 `g++`。优先级为
  `--host-cxx <path>` / `--host-cxx=<path>` > `$HACC_HOST_CXX` > `$HACC_GXX`（旧名，保留兼容）
  > `g++`；解析收敛到 `src/support/toolchain.{hpp,cpp}` 单一实现，避免 driver 与前端两处
  各自解析导致优先级漂移。实际使用的编译器打印到 stderr（`hacc: 主机编译器 = <path>`），
  失败时阶段名也带编译器（`主机编译（clang++）失败: ...`）；显式空值（`--host-cxx=`）
  直接报错而不静默回退。
  **前端系统头探测仍固定优先 `g++`**，与主机编译器解耦：EDG 的 `--g++` 模式按 GCC 语义解析，
  而 clang++ 的 resource-dir 内建头（`stddef.h` 等用 `__has_feature` / `__building_module`）
  会让 EDG 成片报错（实测 55 个错误、`size_t` 直接 undefined）。`--host-cxx` 仅在 g++
  缺失时充当探测回退。
  新增 `unit_toolchain`（优先级 / 兼容名 / `basename_of`）、`e2e_hacc_host_cxx_missing` 与
  `e2e_hacc_host_cxx_empty`（fail loud）、`e2e_hacc_host_cxx_clang_build` / `_clang_run`
  （真用 clang++ 编一遍并在真机跑出 `vectorAdd OK`，验证主机桩与 coolrt 头在 clang 下也成立）。

- **M4.4 原子内建**：`atomicAdd` / `atomicSub` / `atomicExch` / `atomicMin` / `atomicMax` / `atomicCAS`
  （int / unsigned int / float 重载，coolrt `device_builtins.h` 在 `__COOLCC__` 下声明）映射到
  LLVM 原生 `atomicrmw` / `cmpxchg`，落到 PTX `atom.global.<op>.<type>`。
  **不用** `llvm.nvvm.atomic.*`：那套只有 `.cta` / `.sys` 作用域，表达不出 CUDA 默认的 device
  scope（实测见 `docs/m4-subset-s1-plan.md` §3.5）。有符号/无符号 min/max 分别落 `.s32` / `.u32`。
  新增 golden 测试（逐条断言 8 种 `atom.global.*`）与 e2e（128 线程竞争同一地址，
  `atomics OK: sum=128 ...`）。


- **M4.5 指针地址空间传播**：`map_type` 的 `tk_pointer` 不再一律 `addrspace(0)`，改为读取
  被指类型上的 `cool_address_space(n)` 属性（NVPTX 0/1/3/4/5）。带标注的指针变量，其
  GEP / load / store 带上目标地址空间，PTX 直接落 `ld.shared` / `st.shared` 等专用指令；
  未标注仍为 generic（**不猜、不静默升格**），非法取值 fail loud。
  实测增量：`int* p = sdata;` 经 `p` 的读写此前是 generic `ld`/`st`，现在是 `ld.shared`/`st.shared`。
  新增 `pointer_address_space`（golden 三条 PTX 断言 + 真机 e2e）与 `diag_address_space_invalid`。
  实现细节：`cool_address_space` 对 EDG 是未识别属性，实参以 `aak_raw_token`（字面文本）传递，
  故按 token 解析而非读常量节点。

- **M4.6 samples 与边界用例**（收尾 S1）。新增三个面向用户的示例：
  `atomic_reduce.cu`（`atomicAdd` 并发归约，演示「为什么必须用原子」）、
  `device_global.cu`（`__device__` 全局 + 跨 kernel 共享，依赖 ADR 0007）、
  `threadfence.cu`（`__threadfence*` 三种作用域，说明「栅栏保顺序、不提供同步」）。
  新增两个 fail-loud 边界用例：`__device__` 声明在函数内、`atomicAdd(double*)`
  无匹配重载——后者锁住「原子类型不会被悄悄泛化」。

### Changed

- **删除 `whitelizard.txt`（lizard 豁免清单），`make ccn` 不再有白名单**：C13 已把 10 条存量
  债务全部重构清零，清单本身成了空文件；留着它就等于留一条「超标了往这儿写一行」的后门。
  现在 `make ccn` 不传 `-W`，**任何 CCN 超标 / 函数超长都必须改代码**。

  **删除时重做了反向验证**（否则「门禁变哑」无从察觉）：往 `tests/` 喂一个 CCN 12 的探针
  → `make ccn` 报 `warning: probe has ... 12 CCN` 并以 `Error 1` 退出 → 删掉探针 → 复绿。
  道理与 C13 一致：门禁改完必须证明它**还会红**，只证明「现在是绿的」没有意义。

- **CCN 债务清零：`whitelizard.txt` 由 10 条降为 0 条**（TODO C13 收尾）。全部**行为等价**重构，
  `make check` 前后均为 **242/242**、零 SKIP：

  1. `il_to_llvm.cpp` 的类型/运算符分派改为**查表**：`map_type`（11 → 4）、`classify_operator`
     （12 → 3）、`translate_operation`（21 → 3）。最后一个原本是 12 路 `switch` + 7 级
     `if (v == nullptr)` 链——`switch` 的 case 本身就吃满 CCN 预算，只有改表能真正降下来；
     调用翻译器链（atomic → wmma → math → int → builtin → ldg → device）保留原顺序
     （内建识别必须先于同模块 `__device__` 函数，顺序有语义）。顺带发现
     `emit_pointer_arith`（CCN 9）与 `emit_ptx_from_il`（CCN 4）**早已达标**，此前只是清单
     没跟着更新。
  2. `launch_rewrite.cpp`：`rewrite_source`（53 → 5）改为「主循环 + 规则分派」——主循环只剩
     逐字符扫描，每条改写规则（`<<<>>>` / `__global__` / `__constant__` / 三个符号 API）各成
     一个返回 `RewriteStep` 的函数，按首字符 `switch` 分派；`cudaXxx` 与 `coolXxx` 合并成一张
     规则表。`rewrite_launch`（13 → 8）把配置段解析抽成 `parse_launch_config`；
     `split_top_level`（11 → 7）抽出 `is_open_bracket` / `is_close_bracket`。
  3. `driver/main.cpp` 的 `parse_args`（13 → 9）：抽出 `take_stop_flag` / `is_keep_flag` /
     `take_inline_value_option`（`-arch=` 与 `--emit=` 共用一处）。`frontend/main.cpp` 的 `main`
     （12 → 6）按阶段拆成 `emit_host_source` / `invoke_frontend` / `report_il_output`。

  **反向验证**：把一份 CCN 12 的临时文件喂给同一组 lizard 参数，退出码为 1 —— 确认清空清单没有
  把门禁放成哑的。`whitelizard.txt` 保留（`make ccn` 的 `-W` 指向它），文件头写明「新增条目 =
  登记新债务，先确认是不是查表/抽函数就能消」。
  （后续：该文件已于 2026-10-31 删除，见本节开头「删除 `whitelizard.txt`」条。）

- **默认链接的 coolrt 静态库名改为 `libcoolrt_static.a`**（coolruntime 侧同步改名，对齐 CUDA 的
  `libcudart_static.a` 风格；另新增共享库 `libcoolrt.so`）。默认路径仍按 `<coolrt>/build/` 推导，
  `--coolrt-lib` 显式指定不受影响。

- **`(void)expr` 不再导致编译失败**：此前设备端 `translate_cast` 把「转成 void」当成真实类型转换，
  生成非法 IR（`trunc i32 %2 to void` / `sext ptr %2 to void`），LLVM 报
  "void type only allowed for function results"。现按 C++ 语义处理为「丢弃值、保留副作用」：
  不生成任何转换指令，操作数照常求值（`(void)atomicAdd(&g, 1)` 的原子操作仍会执行）。
  `(void)x;` 是抑制未使用变量警告的常见写法，修复前用户很容易撞上。
  新增 e2e 回归（`tests/golden/e2e/void_cast.cu`，同时断言值不被破坏与副作用不丢失）。

- **`coolfe++` 不再默认产出文本 IL**（`*.il.txt`）。此前 `resolve_outputs` 无条件把 `want_text`
  置为 true，且默认名经 `stem_of()` 丢掉了输入文件的目录前缀——结果是**每次**编译都往调用者
  当前目录丢一个 0.5–1.6 MB 的 IL 文本（`hacc` 驱动每次编译都会调 `coolfe++`，仓库根目录曾因此
  累积 11 MB 残留）。现改为：仅 `--emit-il-text[=F]` 显式请求时产出；省略 `=F` 时落在**输入文件
  旁边**（新增 `sibling_with_ext`），不再污染 cwd。移除已无用的 `text_explicit` 字段。
  相关 golden 测试本就显式传 `--emit-il-text=`，断言不变。

### Fixed

- **调用「只有声明、没有定义」的 `__device__` 函数不再静默返回 0**（KI-5，详见
  `docs/known-issues.md`）：此前 `emit_all_routines` 对所有带 `cool_device` 属性的 routine
  无条件发射函数体，「仅声明」那条被末尾兜底补成 `ret 0` 的合法空函数——编译、链接、运行
  全部成功而结果恒为 0（实测 `sqrtf(4.0)` 返回 0）。现改为：仅声明不发射函数体，并在全部
  函数体发射完后统一检查「被引用过却仍无定义」的设备函数，报
  `调用了只有声明、没有定义的设备函数 <name>`。
  **只声明、从未调用**的情况不报错（coolrt 将成批声明数学内建，不能因此让任何 `#include`
  都编不过）。
- **同名「声明 + 定义」不再产生重复 PTX 符号**：`declare_routine` 每次都 `Function::Create`
  新对象，导致 `device_call.cu` 的 PTX 里出现两个同名 `.func`（一个声明、一个有 body）。
  现在纯声明复用同名定义的 LLVM 函数。实测 ptxas 原本就能把调用配到有 body 的那份
  （**数值一直是对的**），本条只消除隐患，不是修错值。
- 新增回归：`tests/golden/negative/undefined_device_fn.cu`（负向，调用必须报错）、
  `tests/golden/negative/declared_unused_device_fn.cu`（正向，不报错且 PTX 不留空函数体）、
  `tests/golden/e2e/device_forward_ref.cu`（前向引用真机数值——M5.4 此前只有 PTX 文本断言，
  从未验证过数值）。

### Added

- 项目骨架（M0）：CMake 构建、`Makefile` 质量入口（`make check`）、`.clang-format`、
  `.gitignore`、`.pre-commit-config.yaml`。
- 三个可执行骨架：`hacc`（驱动，对标 `nvcc`）、`coolfe++`（CUDA 前端，对标 `cudafe++`）、
  `coolicc`（设备端编译器，对标 `cicc`）；均支持 `--version` / `-h`。
- CTest 冒烟测试（unit + 三个 CLI `--version`）。
- 随编译器分发的运行时头占位 `include/coolcc/hacc_runtime.h`。
- **M1.1 设备后端（LLVM IR → PTX）**：`coolicc` 接入 LLVM/NVPTX（`-DHACC_WITH_LLVM=ON`，
  系统 LLVM 锁 19.x，见 C1），支持 `--emit=ptx` / `-arch=sm_XX` / `-o`；最小内核产出
  `.visible .entry`。新增 golden 测试 `golden_device_empty_kernel`。未启用 LLVM 时走占位实现。
- **M1.2.0 前端（`.cu` → EDG IL）**：`coolfe++` 接入 EDG 前端（`-DHACC_WITH_EDG=ON`），
  以子进程调用 `cpfe` 产出 ① 二进制 IL（`-o`，供 `coolicc` 用 `il_read` 读回）与
  ② 人类可读文本 IL（`--il_display`，编译期 dump，规避 `cdisp` 对含属性 IL 的崩溃，见方案 §7.1）。
  新增 `--cpfe` / `--edg-base-dir` / `-o` / `--emit-il-text[=F]` / `-I` / `-D` 选项；
  路径解析优先级：显式参数 > `$HACC_CPFE`/`$HACC_EDG_BASE` > 构建期默认。
  新增单元测试 `unit_edg_invoke` 与 golden 测试 `golden_frontend_empty_kernel[_text]`。
  未启用 EDG 时 `coolfe++` 仍可构建（运行期需显式指定 `cpfe`）。
- **M1.2.1 设备端 IL 读回（`.cil` → routine 列表）**：`coolicc` 新增 `--emit=il-list`，
  链接 EDG 前端库（`-DHACC_WITH_EDG=ON`）用 `il_read` 读回二进制 IL，列出 file scope 的 routine
  并标记内核（`cool_global` 属性）。新增 `src/device/il_read_backend.{hpp,cpp}`（EDG 适配层，
  EDG 类型不外泄）与未启用 EDG 时的 stub；新增 golden 测试 `golden_device_il_list_empty_kernel`。
- **M1.2.2 EDG IL → LLVM IR（最小内核）**：`coolicc` 新增 `--from-il`，把 EDG 二进制 IL（`.cil`）
  翻译为 LLVM IR 并发射 PTX。新增 `src/device/il_to_llvm.{hpp,cpp}`（EDG 适配层，同时 include
  EDG 与 LLVM 头，对外只暴露 hacc 类型）与未启用 EDG/LLVM 时的 stub；一期只处理带 `cool_global`
  属性的**无参内核**，建空 `Function`（调用约定 `ptx_kernel`，属性 `nvptx-kernel`）。
    新增 golden 测试 `golden_device_il_to_ptx_empty_kernel`（`.cu` → `.cil` → PTX）。
- **M1.2.3 EDG IL → LLVM IR（标量参数 + 简单语句）**：`coolicc --from-il` 的翻译器扩展到
  标量参数与简单语句——参数（`tk_routine` 的 `param_type_list` → LLVM 参数）、语句
  （`stmk_expr` / `stmk_if` / `stmk_block` / `stmk_return` / `stmk_decl` / `stmk_init`）、
  表达式（`enk_variable` / `enk_constant` / `enk_operation`：算术/比较/赋值/取址/解引用/转换）、
  类型（`tk_integer` i8..i64 / `tk_float` float/double / `tk_pointer` ptr）。未覆盖的构造一律
  报错（fail loud），不静默产出错误 IR。新增 golden 测试 `golden_frontend_scalar_kernel` 与
  `golden_device_il_to_ptx_scalar_kernel`（`add_kernel(int*, int, int)`，校验参数/算术/分支）。
  实测细节见 [edg-il-reference §5.5](docs/edg-il-reference.md)。
- **M1.2.4 EDG IL → LLVM IR（内建变量 + `__syncthreads`）**：`coolicc --from-il` 的翻译器新增
  两类构造——内建变量成员访问（`threadIdx.x` 等，IL 中为 `eok_dot_field` + `enk_field`）映射到
  NVVM 特殊寄存器读取（`llvm.nvvm.read.ptx.sreg.{tid,ctaid,ntid,nctaid}.{x,y,z}`）；内建函数调用
  （`__syncthreads`，IL 中为 `eok_call` + `enk_routine`）映射到 `llvm.nvvm.barrier0`。内建按**名字**
  识别（与 A2 决策 (a) 一致）。新增 golden 测试 `golden_frontend_tid_kernel` 与
  `golden_device_il_to_ptx_tid_kernel`（`tid_kernel(int*)`，校验 `%tid.x` / `%ctaid.x` / `bar.sync`）。
  实测细节见 [edg-il-reference §5.6](docs/edg-il-reference.md)。
- **`coolfe++` 支持 `#include <cool/...>`（对接 COOLRuntime 运行时头）**：`coolfe++` 无条件定义
  `-D__COOLCC__`（对标 nvcc 的 `__CUDACC__`），使 COOLRuntime 的 `device_builtins.h` 暴露设备端
  内建（`threadIdx` / `__syncthreads` 等）与 `__global__` 等限定符宏；并自动探测 gcc 系统头目录
  以 `--sys_include` 传给 `cpfe`（`cpfe --g++` 不自动带系统 include 路径）。`CMakeLists.txt` 新增
  `HACC_COOLRUNTIME_DIR`（默认 `../coolruntime`，可覆盖）自动定位运行时头；未找到时相关 golden
  测试跳过。
- **M1.2.5 端到端（`.cu` → PTX，`hacc` driver 编排）**：`hacc` driver 从 M0 骨架接入真实流水线——
  解析 `-o` / `-I` / `-arch=sm_XX` / `-keep` / `--emit=ptx`，以子进程编排 `coolfe++`（`.cu` → EDG IL）
  与 `coolicc`（IL → PTX）。子工具按 `argv[0]` **同目录**定位（构建产物在一起），可用
  `$HACC_COOLFE` / `$HACC_COOLICC` 覆盖。新增 `src/driver/pipeline.{hpp,cpp}`（编排逻辑，纯逻辑与
  执行分离）与 `src/support/process.{hpp,cpp}`（通用子进程执行，fork/exec + stderr 捕获）。
  中间 `.cil` 默认删除，`-keep` 保留。新增 e2e 测试 `e2e_hacc_scalar_kernel[_ptx]` 与
  `e2e_hacc_tid_kernel[_ptx]`（`.cu` → PTX，校验内核入口与内建映射）。
- **M2.0 主机源码改写器（`<<<>>>` → `haccLaunch` + 剔除 `__global__` 函数体）**：新增
  `src/host/launch_rewrite.{hpp,cpp}`（纯函数 `rewrite_source`，单趟词法扫描，跳过注释/字符串
  字面量；`<<<` 歧义或括号不配对时 fail loud）。`<<<>>>` 改写为 `haccLaunch(...)`，并剔除
  `__global__` 函数体（host 侧不编译设备代码，见方案 §8.2）。新增单测 `unit_launch_rewrite`
  与 golden `golden_host_vector_add`（对真实 `.cu` 跑改写并与期望 host 源逐字节比对）。
- **M2.1 `coolfe++` 产 device 改写源喂 `cpfe`（含 `<<<>>>` 的 `.cu` → 设备 IL）**：改写器新增
  `keep_global_bodies` 开关（device 源保留 `__global__` 函数体供 cpfe 识别内核，host 源仍剔除）
  并回传 `kernel_names`；新增 `include/coolcc/hacc_device_decls.h`（device 源前置声明 `haccLaunch`
  与 `__COOL_REG_DECL(name)` 宏）。`coolfe++` 生成 device 源（注入声明头 + 每个内核的 `__cool_reg_*`
  声明）写临时文件喂 cpfe，用完删除。新增 IL golden `golden_host_device_il_vector_add`（校验内核
  routine 仍在，防回归）。
- **M2.2 运行时头落定 + 主机桩生成器（内嵌映像 + 惰性注册）**：`include/coolcc/hacc_runtime.h`
  从占位落定为实现——`KernelRegistration`（name/image/size/slot/once）、`resolve`（`call_once`
  惰性 `coolModuleLoadData` + `coolModuleGetFunction`，失败静默返回 `nullptr`）、`to_dim3` 重载、
  `haccLaunch` 模板（实参物化为具名临时，取地址成 `void*[]`）。`resolve` 实现放头文件（inline），
  随生成的 host 源编译、由最终 `g++` 链接 coolrt，hacc 自身工具链不引入 coolrt 依赖。新增
  `src/host/stub_gen.{hpp,cpp}`（为每个内核生成内嵌 PTX 字节数组 + 注册描述，纯文本变换）。
  新增单测 `unit_stub_gen`。
- **M2.3 driver 编排主机编译（`.cu` → 可执行文件）**：`pipeline` 新增 `EmitMode`（`Exe` 默认 /
  `Ptx`）与主机编译阶段——`coolfe++`（产 host 源 + IL）→ `coolicc`（产 PTX）→ 拼桩（读 host 源 +
  PTX，跑改写器拿内核名，`generate_stubs` 拼到 host 源顶部）→ `g++` 编译链接 coolrt。新增
  `resolve_gxx_path` / `build_coolfe_host_args` / `build_gxx_args`；`resolve_coolrt_root` 支持
  显式 > 环境变量 > 构建期默认 > 回退。新增 e2e `e2e_hacc_vector_add_exe`（编译链接成功即通过）。
- **M2.4 指针算术 + 真 vectorAdd e2e 跑通并校验结果**：device 后端新增**指针算术**——EDG 用
  专门运算符 `eok_padd` / `eok_psubtract`（非 `eok_add` / `eok_subtract`）表示指针加减，此前未
  覆盖导致 `*(p + i)` 报「不支持的运算符」。新增 `emit_pointer_arith`：按 pointee 类型发 GEP，
  索引转 i64，减法取负；仅支持「指针 ± 整数」（指针 - 指针留待后续）。`coolfe++` 系统头探测改用
  `g++ -x c++ -E -Wp,-v -`（原 `gcc` 只有 C 头，`<cstdio>` 找不到）。新增
  `tests/golden/e2e/vector_add.cu`（真 vectorAdd：`c[i] = a[i] + b[i]`，`threadIdx.x` 索引，256
  线程，含结果校验；无 CUDA 设备时返回 77 供测试框架 SKIP）。新增测试：指针算术 golden
  `golden_frontend_vector_add_ptr_arith` + `golden_device_il_to_ptx_vector_add_ptr_arith[_gep]`
  （校验 `mul.wide.s32` + `add.s64`）；e2e 真跑 `e2e_hacc_vector_add_run[_build]`（编译 + 运行 +
  校验 `c[i] == 3*i`，`SKIP_RETURN_CODE 77`）。**本机 RTX 4060 上真跑通过**（输出
  `vectorAdd OK: 256 elements verified`）。
- **M3.0 向量类型（聚合参数 + 成员访问）**：device 后端新增**聚合类型**支持——`map_type` 新增
  `tk_struct`/`tk_class`/`tk_union` 分支（`map_struct_type`：遍历 `field_list` 逐成员递归，仅支持
  无位域 POD 聚合）；**向量类型（成员全同标量、2/3/4 个）映射为 LLVM `<N x T>`**（对齐 §8 选型：
  PTX 用 `ld.param.v4.f32` 向量化加载，对齐 16），其余 POD 聚合映射为 `StructType`。新增**普通
  结构体成员访问**（`try_translate_struct_field`：向量类型 load 后 `extractelement`，struct 走
  `CreateStructGEP` + load，按名字在 `field_list` 定位成员索引）。**聚合参数 ABI 经 spike 确认为
  byval**（`.param .align N .b8 [size]`，NVPTX 后端自动发射，无需手动拆解）。
  coolrt 侧 `device_builtins.h` 补全内建向量类型（`float2/3/4`、`int2/4`、`uint2/4`、`double2/4`），
  **带正确对齐**（`float2` align 8、`float4` align 16、`float3` 无 padding align 4，与 CUDA 一致）。
  新增测试：golden `golden_frontend_vector_type` + `golden_device_il_to_ptx_vector_type[_vec]`
  （校验 `ld.param.v4.f32` + `.param .align 16 .b8 add4_param_0[16]`）；e2e
  `e2e_hacc_vector_type_run[_build]`（`float4` 内核参数 + 成员访问，校验 `out == 110`）。
  **本机 RTX 4060 上真跑通过**（输出 `vectorType OK: 110.000000`）。
- **M3.1 `__shared__` 静态共享内存（→ `addrspace(3)` 全局）**：device 后端新增**共享内存**支持——
  `translate_decl` 识别 `cool_shared` 属性，内核内 `__shared__` 变量发射为 `internal addrspace(3) global`
  （名字加 `__shared_` 前缀，避免不同内核同名冲突）；**文件作用域 `__shared__` 报错**（CUDA 不允许）。
  新增 `map_array_type`（`tk_array` → `ArrayType`，仅常量上界）、`eok_array_to_pointer`（数组→指针退化，
  GEP `[0,0]`）、`eok_subscript`（下标 → GEP）；`translate_init` 支持 `dik_constant`/`dik_zero`；
  `KernelContext.locals` 放宽为 `Value*`。新增 e2e `e2e_hacc_shared_reduce_run[_build]`
  （`__shared__ int sdata[256]` + 跨线程读，校验 `sharedReduce OK: 256 elements verified`）。
  **本机 RTX 4060 上真跑通过**。
- **M3.2 `__constant__` 常量内存（→ `addrspace(4)` 全局 + 主机侧符号拷贝）**：新增**常量内存**支持。
  **设备侧**：`il_to_llvm` 识别文件作用域 `cool_constant` 属性，发射 `addrspace(4)` 全局
  （`ExternalLinkage` + **原名**，供运行时按名 `cuModuleGetGlobal` 解析；`isConstant=false` 以避免
  LLVM 把 load 折叠成 initializer）；内核内引用经 `KernelContext.constant_globals` 并入 `locals`
  （新增 `seed_constant_globals`，守住 `build_kernel` 的 CCN 门禁）。**内核内 `__constant__` 报错**
  （CUDA 仅允许文件作用域）。**主机侧**：`KernelRegistration` 新增 `module` 槽位（`resolve()` 保存
  模块句柄）；`hacc_runtime.h` 新增 `haccMemcpyToSymbolAll`（遍历**所有**内核模块填充符号——因每个
  内核是独立模块，同一符号各有一份）；`stub_gen` 为每个 `__constant__` 符号生成 `coolSymbolDesc`
  + 拷贝包装 `__cool_memcpy_to_symbol_<sym>`，并生成全局注册表 `__cool_all_regs[]`。**改写器**：
  `launch_rewrite` 预扫描收集 `__constant__` 名；host 源剔除 `__constant__` 声明（g++ 不认识该关键字）
  并把 `cudaMemcpyToSymbol`/`coolMemcpyToSymbol` 改写为包装调用；device 源把该调用替换为 `(void)0`
  （仅需可解析）。新增 golden `golden_frontend_const_mem` + `golden_device_il_to_ptx_const_mem[_const]`
  （校验 `.visible .const .align 4 .f32 c_scale` + `ld.const.f32`）；e2e `e2e_hacc_const_mem_run[_build]`
  （`__constant__ float c_scale` + `coolMemcpyToSymbol`，校验 `constMem OK: 64 elements verified`）。
  **本机 RTX 4060 上真跑通过**。
- **M3.3 `dim3` 设备侧类型映射（3 分量聚合 → struct）**：修正 `map_struct_type` 的向量识别——
  由「成员数 2/3/4 且全同类型 → `<N x T>`」收紧为「**成员数 2 或 4** 且全同类型 → `<N x T>`」，
  **3 分量类型（`dim3` / `uint3` / `float3`）改映射为 struct `{T,T,T}`**。原因：PTX 只有 `v2`/`v4`
  加载指令、**无 `v3`**，且 LLVM `<3 x T>` 的 store size 会被 padding 到 16 字节，破坏 3 分量类型的
  **12 字节 ABI**（`dim3` 作为内核参数时，主机侧 `sizeof(dim3)==12` 与设备侧 16 字节不匹配，导致
  越界读 + 布局错位）。修正后 `dim3` 参数按 `.param .align 4 .b8 [12]` 传递，成员访问走 struct GEP +
  `ld.param.u32`。新增 golden `golden_frontend_dim3_param` + `golden_device_il_to_ptx_dim3_param[_struct]`
  （校验 `.param .align 4 .b8 dim3_kernel_param_0[12]` + `ld.param.u32`）。**顺带修正 `float3` 的同类
  ABI 隐患**（原 `<3 x float>` 亦为 16 字节）。
- **M3.4 诊断质量（翻译错误带源位置）**：翻译失败消息此前只有成因、无源位置，用户难以定位。
  现按方案 §3.5 输出 `"<文件:行>: <成因>"`——`il_to_llvm` 的 `fail()` 增加可选位置参数，新增
  `format_position()` 用 EDG 的 `conv_seq_to_file_and_line` 把 IL 位置序号转成「文件:行」（`seq==0`
  视为未知）；`translate_expr` 入口补表达式位置（主体抽到 `translate_expr_inner` 以守住 CCN 门禁），
  `build_kernel` 用内核位置兜底语句级错误，文件作用域 `__shared__` 错误补变量位置。`coolfe++` 在
  device 源开头插入的 `#include`/`__COOL_REG_DECL` 会偏移行号，插入后加 `#line 1 "<原始.cu>"`
  重置回原始源行号与文件名。新增 `tests/scripts/check_diag_position.sh` + 两个 golden 用例
  （`diag_bad_op.cu` 不支持的运算符、`diag_bad_shared.cu` 文件作用域 `__shared__`），校验 stderr
  含 `":<行号>: "` 位置前缀。
- **M3.5 samples + 边界用例**：新增面向用户的 `samples/` 示例集（`README.md` + 5 个自包含、
  可编译运行的 `.cu`）：`vector_add`（基础内核）、`vector_type`（`float4` 聚合参数）、
  `shared_reduce`（`__shared__` + `__syncthreads`）、`constant_pi`（`__constant__` +
  `coolMemcpyToSymbol`）、`dim3_grid`（`dim3` 参数）。`tests/CMakeLists.txt` 为每个示例加
  `sample_<name>_build` / `_run` 两个测试（编译 + 运行 + 结果自校验，无设备时按 77 SKIP），
  防止示例腐化。边界用例（fail loud）此前已随 M3.4 落地：`diag_unsupported_while` /
  `diag_unsupported_switch`（子集未覆盖构造）、`diag_type_mismatch`（前端类型错误）、
  `golden_device_local_array_index`（局部数组动态下标正向回归）。本机 RTX 4060 上 5 个示例
  真跑通过；`make check` 68/68 全绿。



### Changed

- **EDG 改为非 ASan 构建，`coolicc` 不再带 ASan**：EDG 在 Linux+Debug 下默认开 ASan
  （`EDG_CPFE_USE_ASAN`），迫使链接方 `coolicc` 也带 `-fsanitize=address`（发布隐患）。
  现 `tools/il_spike/fetch_edg.sh` 传 `-DEDG_CPFE_USE_ASAN=OFF` 重建 EDG，
  `CMakeLists.txt` 去掉 `coolicc` 的 `-fsanitize=address`；`coolicc` 不再依赖 `libasan.so`。
- **lizard 门禁阈值收紧到 CCN 10**：`Makefile` 的 `CCN_THRESHOLD` 由 15 收紧到 10，
  并把 8 个 CCN>10 的函数拆分为职责单一的小函数（行为等价）：`il_to_llvm` 的
  `map_integer_type` / `translate_arith` / `emit_compare` / `build_kernel`，`nvptx_backend`
  的 `emit_ptx`，`edg_invoke` 的 `run_cpfe_once`，`device/main` 与 `frontend/main` 的
  `parse_args`。

### Fixed

- **M1.2.0 `coolfe++` 产出的二进制 IL 无效**：`cpfe` 的 `--il_display` 与 `-o <真实文件>` 不能在同一次
  调用中同时使用（否则 `-o` 写出「显示变体」IL，`il_read` 读回报 `invalid intermediate language file`）；
  且 `--il_display` 不带 `-o` 时会把默认名 `<input-stem>.cil` 的显示变体写到当前目录，可能覆盖二进制 IL。
  现改为**分两次 `cpfe` 调用**（二进制趟 + 文本趟，文本趟用 `-o <临时文件>` 抑制默认写）。
  详见 [方案 §2.4/§7.1](docs/m1.2-il-to-llvm-plan.md) 与 [spike README](tools/il_spike/README.md)。
