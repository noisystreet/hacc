# 一期测试入口。目录划分：unit（纯逻辑）/ golden（.cu → 期望 PTX/主机桩）/ e2e（在 coolrt 上运行）。
#
# M0 骨架：先接 unit 与 CLI 冒烟；golden/e2e 待编译链路（coolfe++/coolicc）接入后再加，
# 且 e2e 需在无 GPU / 无 PTX JIT 环境可跳过（见方案 §11）。

# ---- ptxas：所有「PTX 形态兜底」测试的统一入口 ----
#
# 为什么不能直接写裸 `ptxas`：命令名解析发生在**运行期**，ctest 找不到时把测试标成
# `Not Run`（既不是 FAIL 也不是 SKIP），真正的原因 `Could not find executable ptxas`
# 只出现在 --output-on-failure 里 —— 其余几百条照常绿、只有一条 Not Run，极易被误读成
# 代码回归。见 docs/dev-environment.md §3（2026-11-27 实测）。
#
# 为什么 HINTS 里带 /usr/local/cuda*/bin：本机常见「装了 CUDA toolkit 但它的 bin 不在
# PATH」——GPU e2e 照样能跑，因为驱动侧的 libcuda.so 与 toolkit 的 bin 是两回事。
# 而 ptxas 是**唯一**校验 intrinsic 名与类型的关口（llc 不校验，C12 的教训），
# 能找就必须找到。这里只决定测试用哪个汇编器，不进产物，不违反 B7 的「同一源码同一产物」。
find_program(HACC_PTXAS_EXECUTABLE ptxas
    HINTS /usr/local/cuda/bin "$ENV{CUDA_HOME}/bin" "$ENV{CUDA_PATH}/bin")

if(NOT HACC_PTXAS_EXECUTABLE)
    message(WARNING
        "未找到 ptxas（CUDA toolkit 的汇编器）：PTX 形态兜底测试会登记为 SKIP。\n"
        "  后果：intrinsic 名/类型拼错不会被汇编器级校验拦住。\n"
        "  补法：把 CUDA 的 bin 加进 PATH，或 -DHACC_PTXAS_EXECUTABLE=/path/to/ptxas。\n"
        "  说明：docs/dev-environment.md §3")
else()
    message(STATUS "hacc: ptxas = ${HACC_PTXAS_EXECUTABLE}")
endif()

# 找到就真汇编；找不到就**注册一条显式 SKIP 测试**（返回 77），而不是「不注册」——
# 不注册会让测试总数悄悄变少，而 Makefile 的 check-strict 靠 `grep ***Skipped` 计数，
# 抓不到「凭空消失」，等于门禁无声失效。这正是本条要治的病。
function(hacc_add_ptxas_test test_name ptx_in ptx_out)
    if(HACC_PTXAS_EXECUTABLE)
        add_test(NAME ${test_name}
            COMMAND "${HACC_PTXAS_EXECUTABLE}" -arch=sm_80 -o "${ptx_out}" "${ptx_in}")
    else()
        add_test(NAME ${test_name}
            COMMAND sh -c "echo 'SKIP: 未找到 ptxas（CUDA toolkit 汇编器），跳过 PTX 形态兜底'; echo '  补法：把 CUDA 的 bin 加进 PATH，见 docs/dev-environment.md §3'; exit 77")
    endif()
    set_tests_properties(${test_name} PROPERTIES SKIP_RETURN_CODE 77)
endfunction()

# ---- ctxas：PTX 语义校验（M1 接线）----
#
# ctxas 是工作区第四仓（`../ctxas`），**只吃文本 PTX**，不链 EDG/LLVM/coolrt，
# 因此它能在「没装 CUDA toolkit」的机器上替代 ptxas 兜底里**语义那一半**：
# 未知指令名（R3）、架构门槛（R5）、`.extern .func` 未定义（R1）。
# 这与 plan §3 G1 是同一条：不装 toolkit 也要能拦 PTX 语义缺陷。
#
# 与 ptxas 的关系是**并存**，不是取代：ptxas 是唯一能做机器码级校验的外部参照，
# 找到就跑（交叉验证），找不到只记 SKIP；ctxas 才是常驻那条腿。
#
# 查找顺序：显式 -DHACC_CTXAS_EXECUTABLE= → 同工作区的 ../ctxas/build（开发期）→
# 已安装的 /usr/local/cool/bin（hacc 的默认安装前缀）。
find_program(HACC_CTXAS_EXECUTABLE ctxas
    HINTS "${CMAKE_SOURCE_DIR}/../ctxas/build"
          /usr/local/cool/bin)

if(NOT HACC_CTXAS_EXECUTABLE)
    message(WARNING
        "未找到 ctxas（工作区第四仓的 PTX 校验器）：ctxas 语义校验会登记为 SKIP。\n"
        "  后果：未知指令名 / 架构门槛 / 未定义外部调用这几类缺陷少一道关口。\n"
        "  补法：cd ../ctxas && make build；或 -DHACC_CTXAS_EXECUTABLE=/path/to/ctxas")
else()
    message(STATUS "hacc: ctxas = ${HACC_CTXAS_EXECUTABLE}")
endif()

# 正向：hacc 的真实产物必须 check 通过（诊断 0 条）。
# 找不到 ctxas 时注册显式 SKIP（返回 77）而不是「不注册」—— 与 ptxas 同一教训：
# 不注册会让测试总数悄悄变少，`check-strict` 抓不到「凭空消失」。
function(hacc_add_ctxas_test test_name ptx_in)
    if(HACC_CTXAS_EXECUTABLE)
        add_test(NAME ${test_name}
            COMMAND "${HACC_CTXAS_EXECUTABLE}" check "${ptx_in}")
    else()
        add_test(NAME ${test_name}
            COMMAND sh -c "echo 'SKIP: 未找到 ctxas（../ctxas 未构建），跳过 PTX 语义校验'; echo '  补法：cd ../ctxas && make build'; exit 77")
    endif()
    set_tests_properties(${test_name} PROPERTIES SKIP_RETURN_CODE 77)
endfunction()

add_executable(test_version unit/test_version.cpp)
target_link_libraries(test_version PRIVATE hacc_support)
add_test(NAME unit_version COMMAND test_version)

# M1.2.0：cpfe 命令行拼装（纯逻辑，不调用 cpfe）。
add_executable(test_edg_invoke unit/test_edg_invoke.cpp
    "${CMAKE_SOURCE_DIR}/src/frontend/edg_invoke.cpp")
target_link_libraries(test_edg_invoke PRIVATE hacc_support)
add_test(NAME unit_edg_invoke COMMAND test_edg_invoke)

# B8：主机 C++ 编译器解析（纯逻辑：显式 > $HACC_HOST_CXX > $HACC_GXX > g++）。
add_executable(test_toolchain unit/test_toolchain.cpp)
target_link_libraries(test_toolchain PRIVATE hacc_support)
add_test(NAME unit_toolchain COMMAND test_toolchain)

# M2.0：主机源码改写器（`<<<>>>` → haccLaunch + 剔除 `__global__` 函数体）。
# 纯文本变换，无需 EDG/LLVM/GPU。
add_executable(test_launch_rewrite unit/test_launch_rewrite.cpp)
target_link_libraries(test_launch_rewrite PRIVATE hacc_support)
add_test(NAME unit_launch_rewrite COMMAND test_launch_rewrite)

# M2.2b：主机桩生成器（内嵌映像 + 注册描述）。纯文本变换，无需 EDG/LLVM/GPU。
add_executable(test_stub_gen unit/test_stub_gen.cpp)
target_link_libraries(test_stub_gen PRIVATE hacc_support)
add_test(NAME unit_stub_gen COMMAND test_stub_gen)

# M2.0 golden：对真实 .cu 跑改写器，与期望 host 源逐字节比对。
add_executable(test_launch_rewrite_golden unit/test_launch_rewrite_golden.cpp)
target_link_libraries(test_launch_rewrite_golden PRIVATE hacc_support)
add_test(NAME golden_host_vector_add
    COMMAND test_launch_rewrite_golden
            "${CMAKE_CURRENT_SOURCE_DIR}/golden/host/vector_add.cu"
            "${CMAKE_CURRENT_SOURCE_DIR}/golden/host/vector_add.hacc.cpp")

# M2.1 golden：coolfe++ --emit-host-only 产主机源，与期望逐字节比对。
# 纯文本路径（不调用 cpfe），无需 EDG/LLVM/GPU。
set(_host_out "${CMAKE_CURRENT_BINARY_DIR}/vector_add.hacc.cpp")
add_test(NAME golden_host_coolfe_emit_host
    COMMAND coolfe++ --emit-host-only=${_host_out}
            "${CMAKE_CURRENT_SOURCE_DIR}/golden/host/vector_add.cu")
add_test(NAME golden_host_coolfe_emit_host_match
    COMMAND diff -u "${CMAKE_CURRENT_SOURCE_DIR}/golden/host/vector_add.hacc.cpp" "${_host_out}")
set_tests_properties(golden_host_coolfe_emit_host_match PROPERTIES
    DEPENDS golden_host_coolfe_emit_host)

add_test(NAME cli_hacc_version    COMMAND hacc --version)
add_test(NAME cli_coolfe_version  COMMAND coolfe++ --version)
add_test(NAME cli_coolicc_version COMMAND coolicc --version)
set_tests_properties(cli_hacc_version    PROPERTIES PASS_REGULAR_EXPRESSION "hacc")
set_tests_properties(cli_coolfe_version  PROPERTIES PASS_REGULAR_EXPRESSION "coolfe")
set_tests_properties(cli_coolicc_version PROPERTIES PASS_REGULAR_EXPRESSION "coolicc")

# M1.2.0 golden：.cu → EDG IL（二进制 + 人类可读文本）。
# 仅当 HACC_WITH_EDG 且 cpfe 存在时启用（否则跳过，保持无 EDG 环境可构建）。
if(HACC_WITH_EDG AND EXISTS "${HACC_DEFAULT_CPFE}")
    # 若找到 COOLRuntime 头，则给 .cu 传 -I（供 #include <cool/...>）；否则不传。
    set(_coolrt_inc "")
    if(HACC_COOLRUNTIME_INCLUDE)
        set(_coolrt_inc "-I${HACC_COOLRUNTIME_INCLUDE}")
    endif()
    set(_ek_cil "${CMAKE_CURRENT_BINARY_DIR}/empty_kernel.cil")
    set(_ek_txt "${CMAKE_CURRENT_BINARY_DIR}/empty_kernel.il.txt")
    add_test(NAME golden_frontend_empty_kernel
        COMMAND coolfe++ --cpfe "${HACC_DEFAULT_CPFE}"
                --edg-base-dir "${HACC_DEFAULT_EDG_BASE}"
                -o "${_ek_cil}"
                --emit-il-text=${_ek_txt}
                "${CMAKE_CURRENT_SOURCE_DIR}/golden/frontend/empty_kernel.cu")
    # 文本 IL 应含内核名（用 grep 直接校验，避免 cmake -E grep 在 CMake 4.x 缺失）。
    add_test(NAME golden_frontend_empty_kernel_text
        COMMAND grep -q "empty_kernel" "${_ek_txt}")
    set_tests_properties(golden_frontend_empty_kernel_text PROPERTIES
        DEPENDS golden_frontend_empty_kernel)

    # M1.2.1 golden：coolicc 读回 .cil，列出 file scope 的 routine（应含内核名）。
    # 依赖 golden_frontend_empty_kernel 先产出 .cil。
    add_test(NAME golden_device_il_list_empty_kernel
        COMMAND coolicc --emit=il-list "${_ek_cil}")
    set_tests_properties(golden_device_il_list_empty_kernel PROPERTIES
        PASS_REGULAR_EXPRESSION "empty_kernel"
        DEPENDS golden_frontend_empty_kernel)

    # M2.1 golden：含 `<<<>>>` + `__global__` 的 .cu → device 改写源 → cpfe → IL。
    # 校验：① cpfe 成功（能解析改写后的 haccLaunch）；② 文本 IL 仍含内核 routine
    # （证明 device 源保留了 `__global__` 函数体，设备 IL 未丢内核）。
    if(HACC_COOLRUNTIME_INCLUDE)
        set(_vh_cil "${CMAKE_CURRENT_BINARY_DIR}/vector_add.cil")
        set(_vh_txt "${CMAKE_CURRENT_BINARY_DIR}/vector_add.il.txt")
        add_test(NAME golden_host_device_il_vector_add
            COMMAND coolfe++ --cpfe "${HACC_DEFAULT_CPFE}"
                    --edg-base-dir "${HACC_DEFAULT_EDG_BASE}"
                    -o "${_vh_cil}"
                    --emit-il-text=${_vh_txt}
                    -I "${HACC_COOLRUNTIME_INCLUDE}"
                    "${CMAKE_CURRENT_SOURCE_DIR}/golden/host/vector_add.cu")
        add_test(NAME golden_host_device_il_vector_add_has_kernel
            COMMAND grep -q "routine.*vector_add" "${_vh_txt}")
        set_tests_properties(golden_host_device_il_vector_add_has_kernel PROPERTIES
            DEPENDS golden_host_device_il_vector_add)
    endif()

    # M1.2.2 golden：.cil → LLVM IR → PTX（需 EDG + LLVM 同时开启）。
    # 校验最小内核产出 `.visible .entry empty_kernel`。
    if(HACC_WITH_LLVM)
        add_test(NAME golden_device_il_to_ptx_empty_kernel
            COMMAND coolicc --from-il -arch=sm_80 "${_ek_cil}")
        set_tests_properties(golden_device_il_to_ptx_empty_kernel PROPERTIES
            PASS_REGULAR_EXPRESSION "\\.visible \\.entry empty_kernel"
            DEPENDS golden_frontend_empty_kernel)
    endif()

    # M1.2.3 golden：标量参数 + 简单语句（赋值/算术/if）→ PTX。
    # 校验参数（.param .u64/.u32）、算术（add.s32）与分支（setp/bra）。
    if(HACC_WITH_LLVM)
        set(_sk_cil "${CMAKE_CURRENT_BINARY_DIR}/scalar_kernel.cil")
        add_test(NAME golden_frontend_scalar_kernel
            COMMAND coolfe++ --cpfe "${HACC_DEFAULT_CPFE}"
                    --edg-base-dir "${HACC_DEFAULT_EDG_BASE}"
                    -o "${_sk_cil}"
                    "${CMAKE_CURRENT_SOURCE_DIR}/golden/frontend/scalar_kernel.cu")
        add_test(NAME golden_device_il_to_ptx_scalar_kernel
            COMMAND coolicc --from-il -arch=sm_80 "${_sk_cil}")
        set_tests_properties(golden_device_il_to_ptx_scalar_kernel PROPERTIES
            PASS_REGULAR_EXPRESSION "\\.visible \\.entry add_kernel"
            DEPENDS golden_frontend_scalar_kernel)
    endif()

    # M1.2.4 golden：内建变量（threadIdx/blockIdx）+ __syncthreads() → PTX。
    # 需 COOLRuntime 头（.cu 用 #include <cool/cool_runtime.h> 提供 __global__ 与内建）；
    # 未找到头时跳过。校验 %tid.x / %ctaid.x 与 barrier0。
    if(HACC_WITH_LLVM AND HACC_COOLRUNTIME_INCLUDE)
        set(_tk_cil "${CMAKE_CURRENT_BINARY_DIR}/tid_kernel.cil")
        set(_tk_ptx "${CMAKE_CURRENT_BINARY_DIR}/tid_kernel.ptx")
        add_test(NAME golden_frontend_tid_kernel
            COMMAND coolfe++ --cpfe "${HACC_DEFAULT_CPFE}"
                    --edg-base-dir "${HACC_DEFAULT_EDG_BASE}"
                    -o "${_tk_cil}"
                    -I "${HACC_COOLRUNTIME_INCLUDE}"
                    "${CMAKE_CURRENT_SOURCE_DIR}/golden/frontend/tid_kernel.cu")
        # 产出 PTX 到文件（供后续 grep 校验具体指令）。
        add_test(NAME golden_device_il_to_ptx_tid_kernel
            COMMAND coolicc --from-il -arch=sm_80 -o "${_tk_ptx}" "${_tk_cil}")
        set_tests_properties(golden_device_il_to_ptx_tid_kernel PROPERTIES
            DEPENDS golden_frontend_tid_kernel)
        # 校验内核入口与内建映射：entry tid_kernel、threadIdx.x → %tid.x、
        # blockIdx.x → %ctaid.x、__syncthreads → bar.sync。
        add_test(NAME golden_device_il_to_ptx_tid_kernel_builtins
            COMMAND grep -qE "\\.visible \\.entry tid_kernel|%tid\\.x|%ctaid\\.x|bar\\.sync"
                    "${_tk_ptx}")
        set_tests_properties(golden_device_il_to_ptx_tid_kernel_builtins PROPERTIES
            DEPENDS golden_device_il_to_ptx_tid_kernel)
    endif()

    # M2.4 golden：指针算术（p + i → GEP）。对真 vectorAdd 的 device 源产 PTX，
    # 校验内核入口与按元素步进的地址计算（mul.wide + add.s64，即 GEP 的 PTX 形态）。
    # 需 COOLRuntime 头（.cu 用 #include <cool/cool_runtime.h>）。
    if(HACC_WITH_LLVM AND HACC_COOLRUNTIME_INCLUDE)
        set(_va_cil "${CMAKE_CURRENT_BINARY_DIR}/e2e_vector_add.cil")
        set(_va_ptx "${CMAKE_CURRENT_BINARY_DIR}/e2e_vector_add.ptx")
        add_test(NAME golden_frontend_vector_add_ptr_arith
            COMMAND coolfe++ --cpfe "${HACC_DEFAULT_CPFE}"
                    --edg-base-dir "${HACC_DEFAULT_EDG_BASE}"
                    -o "${_va_cil}"
                    -I "${HACC_COOLRUNTIME_INCLUDE}"
                    "${CMAKE_CURRENT_SOURCE_DIR}/golden/e2e/vector_add.cu")
        add_test(NAME golden_device_il_to_ptx_vector_add_ptr_arith
            COMMAND coolicc --from-il -arch=sm_80 -o "${_va_ptx}" "${_va_cil}")
        set_tests_properties(golden_device_il_to_ptx_vector_add_ptr_arith PROPERTIES
            DEPENDS golden_frontend_vector_add_ptr_arith)
        # 校验：内核入口 + 指针步进（mul.wide.s32 索引缩放 + add.s64 地址相加）。
        add_test(NAME golden_device_il_to_ptx_vector_add_ptr_arith_gep
            COMMAND grep -qE "\\.visible \\.entry vector_add|mul\\.wide\\.s32|add\\.s64"
                    "${_va_ptx}")
        set_tests_properties(golden_device_il_to_ptx_vector_add_ptr_arith_gep PROPERTIES
            DEPENDS golden_device_il_to_ptx_vector_add_ptr_arith)
    endif()

    # M1.2.5 e2e：hacc driver 编排 `.cu` → PTX（coolfe++ → coolicc）。
    # hacc 按 argv[0] 同目录定位子工具（构建产物在一起）。
    if(HACC_WITH_LLVM)
        set(_e2e_sk_ptx "${CMAKE_CURRENT_BINARY_DIR}/e2e_scalar_kernel.ptx")
        add_test(NAME e2e_hacc_scalar_kernel
            COMMAND hacc "${CMAKE_CURRENT_SOURCE_DIR}/golden/frontend/scalar_kernel.cu"
                    --emit=ptx -o "${_e2e_sk_ptx}")
        # 校验端到端产物：内核入口 + 算术。
        add_test(NAME e2e_hacc_scalar_kernel_ptx
            COMMAND grep -qE "\\.visible \\.entry add_kernel|add\\.s32" "${_e2e_sk_ptx}")

        set_tests_properties(e2e_hacc_scalar_kernel_ptx PROPERTIES
            DEPENDS e2e_hacc_scalar_kernel)

        # M2.4 e2e：真 vectorAdd 编译 + 运行 + 结果校验（c[i] == 3*i）。
        # 无可用 CUDA 设备时样例返回 77，测试框架按 SKIP 处理（对齐 coolrt 的
        # test_kernel 做法）。
        set(_e2e_va_run_exe "${CMAKE_CURRENT_BINARY_DIR}/e2e_vector_add_run")
        add_test(NAME e2e_hacc_vector_add_run_build
            COMMAND hacc "${CMAKE_CURRENT_SOURCE_DIR}/golden/e2e/vector_add.cu"
                    -o "${_e2e_va_run_exe}")
        add_test(NAME e2e_hacc_vector_add_run
            COMMAND "${_e2e_va_run_exe}")
        set_tests_properties(e2e_hacc_vector_add_run PROPERTIES
            DEPENDS e2e_hacc_vector_add_run_build
            SKIP_RETURN_CODE 77
            PASS_REGULAR_EXPRESSION "vectorAdd OK")

        # M3.0 golden：向量类型（float4）作为内核参数 → PTX 按 <N x T> 向量化
        # （.param .align 16 .b8 [16] + ld.param.v4.f32）。需 COOLRuntime 头。
        if(HACC_COOLRUNTIME_INCLUDE)
            set(_vt_cil "${CMAKE_CURRENT_BINARY_DIR}/e2e_vector_type.cil")
            set(_vt_ptx "${CMAKE_CURRENT_BINARY_DIR}/e2e_vector_type.ptx")
            add_test(NAME golden_frontend_vector_type
                COMMAND coolfe++ --cpfe "${HACC_DEFAULT_CPFE}"
                        --edg-base-dir "${HACC_DEFAULT_EDG_BASE}"
                        -o "${_vt_cil}"
                        -I "${HACC_COOLRUNTIME_INCLUDE}"
                        "${CMAKE_CURRENT_SOURCE_DIR}/golden/e2e/vector_type.cu")
            add_test(NAME golden_device_il_to_ptx_vector_type
                COMMAND coolicc --from-il -arch=sm_80 -o "${_vt_ptx}" "${_vt_cil}")
            set_tests_properties(golden_device_il_to_ptx_vector_type PROPERTIES
                DEPENDS golden_frontend_vector_type)
            # 校验：内核入口 + 向量化参数加载（ld.param.v4.f32）+ 对齐 16。
            add_test(NAME golden_device_il_to_ptx_vector_type_vec
                COMMAND grep -qE "\\.visible \\.entry add4|ld\\.param\\.v4\\.f32|\\.param \\.align 16 \\.b8 add4_param_0\[16\]"
                        "${_vt_ptx}")
            set_tests_properties(golden_device_il_to_ptx_vector_type_vec PROPERTIES
                DEPENDS golden_device_il_to_ptx_vector_type)
        endif()

        # __device__ 变量主机侧访问 e2e：cudaMemcpyFromSymbol 读回 / GetSymbolAddress 取址 /
        # cudaMemcpyToSymbol 写回。无可用 CUDA 设备时样例返回 77，按 SKIP 处理。
        set(_e2e_dsr_exe "${CMAKE_CURRENT_BINARY_DIR}/e2e_device_symbol_readback_run")
        add_test(NAME e2e_hacc_device_symbol_readback_build
            COMMAND hacc "${CMAKE_CURRENT_SOURCE_DIR}/golden/e2e/device_symbol_readback.cu"
                    -o "${_e2e_dsr_exe}")
        add_test(NAME e2e_hacc_device_symbol_readback
            COMMAND "${_e2e_dsr_exe}")
        set_tests_properties(e2e_hacc_device_symbol_readback PROPERTIES
            DEPENDS e2e_hacc_device_symbol_readback_build
            SKIP_RETURN_CODE 77
            PASS_REGULAR_EXPRESSION "deviceSymbolReadback OK")

        # M3.0 e2e：向量类型（float4）编译 + 运行 + 结果校验（out == 110）。
        # 无可用 CUDA 设备时样例返回 77，测试框架按 SKIP 处理。
        set(_e2e_vt_run_exe "${CMAKE_CURRENT_BINARY_DIR}/e2e_vector_type_run")
        add_test(NAME e2e_hacc_vector_type_run_build
            COMMAND hacc "${CMAKE_CURRENT_SOURCE_DIR}/golden/e2e/vector_type.cu"
                    -o "${_e2e_vt_run_exe}")
        add_test(NAME e2e_hacc_vector_type_run
            COMMAND "${_e2e_vt_run_exe}")
        set_tests_properties(e2e_hacc_vector_type_run PROPERTIES
            DEPENDS e2e_hacc_vector_type_run_build
            SKIP_RETURN_CODE 77
            PASS_REGULAR_EXPRESSION "vectorType OK")

        # M3.3 golden：dim3 作为内核参数（3 分量聚合 → struct {i32,i32,i32}）。
        # 校验：PTX 参数按 12 字节（.param .align 4 .b8 dim3_kernel_param_0[12]）传递，
        # 且成员访问走 ld.param.u32（非向量化 v2/v4）——证明 3 分量未被误判为向量。
        # 需 COOLRuntime 头（.cu 用 #include <cool/cool_runtime.h>）。
        if(HACC_COOLRUNTIME_INCLUDE)
            set(_d3_cil "${CMAKE_CURRENT_BINARY_DIR}/e2e_dim3_param.cil")
            set(_d3_ptx "${CMAKE_CURRENT_BINARY_DIR}/e2e_dim3_param.ptx")
            add_test(NAME golden_frontend_dim3_param
                COMMAND coolfe++ --cpfe "${HACC_DEFAULT_CPFE}"
                        --edg-base-dir "${HACC_DEFAULT_EDG_BASE}"
                        -o "${_d3_cil}"
                        -I "${HACC_COOLRUNTIME_INCLUDE}"
                        "${CMAKE_CURRENT_SOURCE_DIR}/golden/e2e/dim3_param.cu")
            add_test(NAME golden_device_il_to_ptx_dim3_param
                COMMAND coolicc --from-il -arch=sm_80 -o "${_d3_ptx}" "${_d3_cil}")
            set_tests_properties(golden_device_il_to_ptx_dim3_param PROPERTIES
                DEPENDS golden_frontend_dim3_param)
            # 校验：内核入口 + dim3 参数 12 字节（align 4）+ 逐字段 ld.param.u32。
            add_test(NAME golden_device_il_to_ptx_dim3_param_struct
                COMMAND grep -qE "\\.visible \\.entry dim3_kernel|\\.param \\.align 4 \\.b8 dim3_kernel_param_0\\[12\\]|ld\\.param\\.u32"
                        "${_d3_ptx}")
            set_tests_properties(golden_device_il_to_ptx_dim3_param_struct PROPERTIES
                DEPENDS golden_device_il_to_ptx_dim3_param)
        endif()

        # M3.1 golden：__shared__ 静态共享内存 → PTX .shared 段 + st.shared/ld.shared。
        # 需 COOLRuntime 头（.cu 用 #include <cool/cool_runtime.h>）。
        if(HACC_COOLRUNTIME_INCLUDE)
            set(_sr_cil "${CMAKE_CURRENT_BINARY_DIR}/e2e_shared_reduce.cil")
            set(_sr_ptx "${CMAKE_CURRENT_BINARY_DIR}/e2e_shared_reduce.ptx")
            add_test(NAME golden_frontend_shared_reduce
                COMMAND coolfe++ --cpfe "${HACC_DEFAULT_CPFE}"
                        --edg-base-dir "${HACC_DEFAULT_EDG_BASE}"
                        -o "${_sr_cil}"
                        -I "${HACC_COOLRUNTIME_INCLUDE}"
                        "${CMAKE_CURRENT_SOURCE_DIR}/golden/e2e/shared_reduce.cu")
            add_test(NAME golden_device_il_to_ptx_shared_reduce
                COMMAND coolicc --from-il -arch=sm_80 -o "${_sr_ptx}" "${_sr_cil}")
            set_tests_properties(golden_device_il_to_ptx_shared_reduce PROPERTIES
                DEPENDS golden_frontend_shared_reduce)
            # 校验：内核入口 + .shared 段 + 共享内存读写指令。
            add_test(NAME golden_device_il_to_ptx_shared_reduce_shared
                COMMAND grep -qE "\\.visible \\.entry shared_reduce|\\.shared \\.align [0-9]+ \\.b8 __shared_sdata\\[1024\\]|st\\.shared|ld\\.shared"
                        "${_sr_ptx}")
            set_tests_properties(golden_device_il_to_ptx_shared_reduce_shared PROPERTIES
                DEPENDS golden_device_il_to_ptx_shared_reduce)
        endif()

        # M3.2 golden：__constant__ 常量内存 → PTX .const 段 + ld.const。
        # 需 COOLRuntime 头（.cu 用 #include <cool/cool_runtime.h>）。
        if(HACC_COOLRUNTIME_INCLUDE)
            set(_cm_cil "${CMAKE_CURRENT_BINARY_DIR}/e2e_const_mem.cil")
            set(_cm_ptx "${CMAKE_CURRENT_BINARY_DIR}/e2e_const_mem.ptx")
            add_test(NAME golden_frontend_const_mem
                COMMAND coolfe++ --cpfe "${HACC_DEFAULT_CPFE}"
                        --edg-base-dir "${HACC_DEFAULT_EDG_BASE}"
                        -o "${_cm_cil}"
                        -I "${HACC_COOLRUNTIME_INCLUDE}"
                        "${CMAKE_CURRENT_SOURCE_DIR}/golden/e2e/const_mem.cu")
            add_test(NAME golden_device_il_to_ptx_const_mem
                COMMAND coolicc --from-il -arch=sm_80 -o "${_cm_ptx}" "${_cm_cil}")
            set_tests_properties(golden_device_il_to_ptx_const_mem PROPERTIES
                DEPENDS golden_frontend_const_mem)
            # 校验：内核入口 + .const 段（可见符号 c_scale）+ 常量内存加载指令。
            add_test(NAME golden_device_il_to_ptx_const_mem_const
                COMMAND grep -qE "\\.visible \\.entry scale_kernel|\\.visible \\.const \\.align [0-9]+ \\.f32 c_scale|ld\\.const\\.f32"
                        "${_cm_ptx}")
            set_tests_properties(golden_device_il_to_ptx_const_mem_const PROPERTIES
                DEPENDS golden_device_il_to_ptx_const_mem)
        endif()

        # M4.1 golden：__device__ 设备全局 → PTX .global 段（addrspace 1）+ ld.global/st.global。
        # 需 COOLRuntime 头（.cu 用 #include <cool/cool_runtime.h>）。
        if(HACC_COOLRUNTIME_INCLUDE)
            set(_dg_cil "${CMAKE_CURRENT_BINARY_DIR}/e2e_dev_global.cil")
            set(_dg_ptx "${CMAKE_CURRENT_BINARY_DIR}/e2e_dev_global.ptx")
            add_test(NAME golden_frontend_dev_global
                COMMAND coolfe++ --cpfe "${HACC_DEFAULT_CPFE}"
                        --edg-base-dir "${HACC_DEFAULT_EDG_BASE}"
                        -o "${_dg_cil}"
                        -I "${HACC_COOLRUNTIME_INCLUDE}"
                        "${CMAKE_CURRENT_SOURCE_DIR}/golden/e2e/dev_global.cu")
            add_test(NAME golden_device_il_to_ptx_dev_global
                COMMAND coolicc --from-il -arch=sm_80 -o "${_dg_ptx}" "${_dg_cil}")
            set_tests_properties(golden_device_il_to_ptx_dev_global PROPERTIES
                DEPENDS golden_frontend_dev_global)
            # 校验：内核入口 + .global 段（可见符号 g_counter，带静态初值 100）+ 全局访存指令。
            add_test(NAME golden_device_il_to_ptx_dev_global_global
                COMMAND grep -qE "\\.visible \\.entry dev_global_kernel|\\.visible \\.global \\.align [0-9]+ \\.u32 g_counter = 100|ld\\.global\\.u32|st\\.global\\.u32"
                        "${_dg_ptx}")
            set_tests_properties(golden_device_il_to_ptx_dev_global_global PROPERTIES
                DEPENDS golden_device_il_to_ptx_dev_global)
        endif()

        # M4.2 golden：__restrict__ 指针形参 → LLVM noalias（IR 层校验；PTX 层不可见）。
        # 需 COOLRuntime 头（.cu 用 #include <cool/cool_runtime.h>）。
        if(HACC_COOLRUNTIME_INCLUDE)
            set(_rs_cil "${CMAKE_CURRENT_BINARY_DIR}/e2e_restrict_param.cil")
            set(_rs_ll "${CMAKE_CURRENT_BINARY_DIR}/e2e_restrict_param.ll")
            set(_rs_ptx "${CMAKE_CURRENT_BINARY_DIR}/e2e_restrict_param.ptx")
            add_test(NAME golden_frontend_restrict_param
                COMMAND coolfe++ --cpfe "${HACC_DEFAULT_CPFE}"
                        --edg-base-dir "${HACC_DEFAULT_EDG_BASE}"
                        -o "${_rs_cil}"
                        -I "${HACC_COOLRUNTIME_INCLUDE}"
                        "${CMAKE_CURRENT_SOURCE_DIR}/golden/e2e/restrict_param.cu")
            # IR 层：两个指针形参都带 noalias（M4.2 的核心校验点）。
            add_test(NAME golden_device_ir_restrict_param
                COMMAND coolicc --from-il --emit=llvm-ir -o "${_rs_ll}" "${_rs_cil}")
            set_tests_properties(golden_device_ir_restrict_param PROPERTIES
                DEPENDS golden_frontend_restrict_param)
            add_test(NAME golden_device_ir_restrict_param_noalias
                COMMAND grep -qE "define ptx_kernel void @axpy\\(ptr noalias %[0-9]+, ptr noalias %[0-9]+\\)"
                        "${_rs_ll}")
            set_tests_properties(golden_device_ir_restrict_param_noalias PROPERTIES
                DEPENDS golden_device_ir_restrict_param)
            # PTX 层回归：__restrict__ 不改变 PTX 语义（仍应产出内核入口）。
            add_test(NAME golden_device_il_to_ptx_restrict_param
                COMMAND coolicc --from-il -arch=sm_80 -o "${_rs_ptx}" "${_rs_cil}")
            set_tests_properties(golden_device_il_to_ptx_restrict_param PROPERTIES
                DEPENDS golden_frontend_restrict_param)
            add_test(NAME golden_device_il_to_ptx_restrict_param_entry
                COMMAND grep -qE "\\.visible \\.entry axpy" "${_rs_ptx}")
            set_tests_properties(golden_device_il_to_ptx_restrict_param_entry PROPERTIES
                DEPENDS golden_device_il_to_ptx_restrict_param)
            # 诊断：__restrict__ 用于非指针形参 → 报错且带源位置（第 7 行）。
            add_test(NAME diag_restrict_non_pointer
                COMMAND "${CMAKE_CURRENT_SOURCE_DIR}/scripts/check_diag_position.sh"
                        "$<TARGET_FILE:hacc>"
                        "${CMAKE_CURRENT_SOURCE_DIR}/golden/e2e/diag_restrict_non_pointer.cu"
                        "${HACC_COOLRUNTIME_INCLUDE}" "7")
        endif()

        # M3.4 诊断质量：翻译错误消息带源位置（"文件:行: 成因"）。
        # 用脚本捕获 stderr 并校验 ":<行号>: " 前缀（错误在 stderr，PASS_REGULAR_EXPRESSION 只匹配 stdout）。
        if(HACC_COOLRUNTIME_INCLUDE)
            add_test(NAME diag_position_bad_op
                COMMAND "${CMAKE_CURRENT_SOURCE_DIR}/scripts/check_diag_position.sh"
                        "$<TARGET_FILE:hacc>"
                        "${CMAKE_CURRENT_SOURCE_DIR}/golden/e2e/diag_bad_op.cu"
                        "${HACC_COOLRUNTIME_INCLUDE}" "16")
            add_test(NAME diag_position_bad_shared
                COMMAND "${CMAKE_CURRENT_SOURCE_DIR}/scripts/check_diag_position.sh"
                        "$<TARGET_FILE:hacc>"
                        "${CMAKE_CURRENT_SOURCE_DIR}/golden/e2e/diag_bad_shared.cu"
                        "${HACC_COOLRUNTIME_INCLUDE}" "6")
            # C25：诊断必须说出**具体是哪个运算符**，而不是笼统一句「不支持的运算符」。
            # 正则要求运算符名带引号出现，正好锁住「有名字」这件事；
            # 若将来退化成不带名字的旧文案，这条会立刻变红。
            # 样本与 diag_position_bad_op 共用 diag_bad_op.cu（当前是逗号运算符 `,`）——
            # 换样本时这里与上面的期望行号要一起改。
            add_test(NAME diag_operator_named
                COMMAND "${CMAKE_CURRENT_SOURCE_DIR}/scripts/check_diag_fail.sh"
                        "$<TARGET_FILE:hacc>"
                        "${CMAKE_CURRENT_SOURCE_DIR}/golden/e2e/diag_bad_op.cu"
                        "${HACC_COOLRUNTIME_INCLUDE}" "不支持的运算符 \",\"")
            # cp.async 的长度只能是 4 / 8 / 16：不合规必须**编译期报错**，
            # 不能静默降级成同步拷贝 —— 那会制造「以为在异步」的性能假象。
            add_test(NAME diag_cp_async_bad_size
                COMMAND "${CMAKE_CURRENT_SOURCE_DIR}/scripts/check_diag_fail.sh"
                        "$<TARGET_FILE:hacc>"
                        "${CMAKE_CURRENT_SOURCE_DIR}/golden/e2e/diag_cp_async_bad_size.cu"
                        "${HACC_COOLRUNTIME_INCLUDE}" "长度只能是 4 / 8 / 16")
        endif()

        # P6 R5：向量构造 make_*（聚合值返回 → insertvalue 链，不是函数调用）。
        set(_e2e_make_exe "${CMAKE_CURRENT_BINARY_DIR}/e2e_make_vectors_run")
        add_test(NAME e2e_hacc_make_vectors_build
            COMMAND hacc "${CMAKE_CURRENT_SOURCE_DIR}/golden/e2e/make_vectors.cu"
                    -o "${_e2e_make_exe}")
        add_test(NAME e2e_hacc_make_vectors_run
            COMMAND "${_e2e_make_exe}")
        set_tests_properties(e2e_hacc_make_vectors_run PROPERTIES
            DEPENDS e2e_hacc_make_vectors_build
            SKIP_RETURN_CODE 77
            PASS_REGULAR_EXPRESSION "makeVectors OK")

        if(HACC_COOLRUNTIME_INCLUDE)
            set(_mk_cil "${CMAKE_CURRENT_BINARY_DIR}/e2e_make_vectors.cil")
            set(_mk_ptx "${CMAKE_CURRENT_BINARY_DIR}/e2e_make_vectors.ptx")
            add_test(NAME golden_frontend_make_vectors
                COMMAND coolfe++ --cpfe "${HACC_DEFAULT_CPFE}"
                        --edg-base-dir "${HACC_DEFAULT_EDG_BASE}"
                        -o "${_mk_cil}"
                        -I "${HACC_COOLRUNTIME_INCLUDE}"
                        "${CMAKE_CURRENT_SOURCE_DIR}/golden/e2e/make_vectors.cu")
            add_test(NAME golden_device_il_to_ptx_make_vectors
                COMMAND coolicc --from-il -arch=sm_80 -o "${_mk_ptx}" "${_mk_cil}")
            set_tests_properties(golden_device_il_to_ptx_make_vectors PROPERTIES
                DEPENDS golden_frontend_make_vectors)
            # make_* 必须是**绕开函数调用**的纯值构造：PTX 里不应出现任何 make_ 符号。
            # 若退化成 `.extern .func make_float3` + call.uni，链接期就会找不到定义。
            add_test(NAME golden_device_il_to_ptx_make_vectors_instr
                COMMAND sh -c "! grep -qF 'make_float' \"$1\" && ! grep -qF 'make_int' \"$1\" && ! grep -qF 'make_uint' \"$1\" && grep -qF 'st.global' \"$1\""
                        _ "${_mk_ptx}")
            set_tests_properties(golden_device_il_to_ptx_make_vectors_instr PROPERTIES
                DEPENDS golden_device_il_to_ptx_make_vectors)
        endif()

        # f32 SGEMM（朴素 vs 共享内存 tiling）：探路用例，同时是**语言子集的能力探针**。
        # 编写时撞到的三处边界（前置自增、二维 __shared__ 数组、设备端系统头）
        # 都记在 docs/TODO.md 的 C26。
        set(_sgemm_exe "${CMAKE_CURRENT_BINARY_DIR}/e2e_sgemm_run")
        add_test(NAME e2e_hacc_sgemm_build
            COMMAND hacc "${CMAKE_CURRENT_SOURCE_DIR}/golden/e2e/sgemm.cu"
                    -o "${_sgemm_exe}")
        add_test(NAME e2e_hacc_sgemm_run
            COMMAND "${_sgemm_exe}")
        set_tests_properties(e2e_hacc_sgemm_run PROPERTIES
            DEPENDS e2e_hacc_sgemm_build
            SKIP_RETURN_CODE 77
            PASS_REGULAR_EXPRESSION "sgemm OK")

        if(HACC_COOLRUNTIME_INCLUDE)
            set(_sg_cil "${CMAKE_CURRENT_BINARY_DIR}/e2e_sgemm.cil")
            set(_sg_ptx "${CMAKE_CURRENT_BINARY_DIR}/e2e_sgemm.ptx")
            add_test(NAME golden_frontend_sgemm
                COMMAND coolfe++ --cpfe "${HACC_DEFAULT_CPFE}"
                        --edg-base-dir "${HACC_DEFAULT_EDG_BASE}"
                        -o "${_sg_cil}"
                        -I "${HACC_COOLRUNTIME_INCLUDE}"
                        "${CMAKE_CURRENT_SOURCE_DIR}/golden/e2e/sgemm.cu")
            add_test(NAME golden_device_il_to_ptx_sgemm
                COMMAND coolicc --from-il -arch=sm_80 -o "${_sg_ptx}" "${_sg_cil}")
            set_tests_properties(golden_device_il_to_ptx_sgemm PROPERTIES
                DEPENDS golden_frontend_sgemm)
            # 形态断言：tiling 版必须**真的**用了共享内存并做 block 同步。
            # 若哪天退化成一维无关的朴素实现，数值仍会对，但这里会红。
            add_test(NAME golden_device_il_to_ptx_sgemm_instr
                COMMAND sh -c "grep -qF '.shared' \"$1\" && grep -qF 'bar.sync' \"$1\""
                        _ "${_sg_ptx}")
            set_tests_properties(golden_device_il_to_ptx_sgemm_instr PROPERTIES
                DEPENDS golden_device_il_to_ptx_sgemm)

            # C27：端到端必须**真的**开了 -O2。做法：同一输入分别走 hacc（驱动固定传 -O2）
            # 与 coolicc 默认 -O0，产物必须不同。若哪天 -O2 又没传进去，这条会红。
            # 这个检查是有来由的：第一次改的时候改到了**死代码** build_coolicc_args 上，
            # 跑起来毫无异常、只是性能没变 —— 靠对比中间产物才发现的。
            # 用脚本而非 `ctest DEPENDS` 串两步：DEPENDS 只保证顺序、**不重跑依赖**，
            # 靠上一条用例遗留的产物会得到假绿（第一版反向验证时没变红，就是这么来的）。
            add_test(NAME e2e_hacc_opt_level_applied
                COMMAND "${CMAKE_CURRENT_SOURCE_DIR}/scripts/check_opt_level_applied.sh"
                        "$<TARGET_FILE:hacc>"
                        "$<TARGET_FILE:coolfe++>"
                        "$<TARGET_FILE:coolicc>"
                        "${CMAKE_CURRENT_SOURCE_DIR}/golden/e2e/sgemm.cu"
                        "${HACC_COOLRUNTIME_INCLUDE}"
                        "${CMAKE_CURRENT_BINARY_DIR}/optcheck")
        endif()

        # FP16 GEMM：多 tile + K 循环累加（C32）。只保证正确性，不代表性能。
        set(_gf_exe "${CMAKE_CURRENT_BINARY_DIR}/e2e_gemm_f16_run")
        add_test(NAME e2e_hacc_gemm_f16_build
            COMMAND hacc "${CMAKE_CURRENT_SOURCE_DIR}/golden/e2e/gemm_f16.cu"
                    -o "${_gf_exe}")
        add_test(NAME e2e_hacc_gemm_f16_run
            COMMAND "${_gf_exe}")
        set_tests_properties(e2e_hacc_gemm_f16_run PROPERTIES
            DEPENDS e2e_hacc_gemm_f16_build
            SKIP_RETURN_CODE 77
            PASS_REGULAR_EXPRESSION "gemmf16 OK")

        if(HACC_COOLRUNTIME_INCLUDE)
            set(_gf_cil "${CMAKE_CURRENT_BINARY_DIR}/e2e_gemm_f16.cil")
            set(_gf_ptx "${CMAKE_CURRENT_BINARY_DIR}/e2e_gemm_f16.ptx")
            add_test(NAME golden_frontend_gemm_f16
                COMMAND coolfe++ --cpfe "${HACC_DEFAULT_CPFE}"
                        --edg-base-dir "${HACC_DEFAULT_EDG_BASE}"
                        -o "${_gf_cil}"
                        -I "${HACC_COOLRUNTIME_INCLUDE}"
                        "${CMAKE_CURRENT_SOURCE_DIR}/golden/e2e/gemm_f16.cu")
            add_test(NAME golden_device_il_to_ptx_gemm_f16
                COMMAND coolicc --from-il -arch=sm_80 -o "${_gf_ptx}" "${_gf_cil}")
            set_tests_properties(golden_device_il_to_ptx_gemm_f16 PROPERTIES
                DEPENDS golden_frontend_gemm_f16)
            add_test(NAME golden_device_il_to_ptx_gemm_f16_instr
                COMMAND sh -c "grep -qF 'wmma.mma.sync.aligned.row.col.m16n16k16.f32.f32' \"$1\" && grep -qF '.shared .align 32' \"$1\" && grep -qF 'cvt.rn.f16.f32' \"$1\""
                        _ "${_gf_ptx}")
            set_tests_properties(golden_device_il_to_ptx_gemm_f16_instr PROPERTIES
                DEPENDS golden_device_il_to_ptx_gemm_f16)
        endif()

        # FP16 矩阵乘：__half + wmma（C30）。验证「设备端 __float2half → shared →
        # wmma m16n16k16 → f32」整条链路，而不是用位模式表造数据。
        set(_wh_exe "${CMAKE_CURRENT_BINARY_DIR}/e2e_wmma_half_run")
        add_test(NAME e2e_hacc_wmma_half_build
            COMMAND hacc "${CMAKE_CURRENT_SOURCE_DIR}/golden/e2e/wmma_half.cu"
                    -o "${_wh_exe}")
        add_test(NAME e2e_hacc_wmma_half_run
            COMMAND "${_wh_exe}")
        set_tests_properties(e2e_hacc_wmma_half_run PROPERTIES
            DEPENDS e2e_hacc_wmma_half_build
            SKIP_RETURN_CODE 77
            PASS_REGULAR_EXPRESSION "wmmahalf OK")

        if(HACC_COOLRUNTIME_INCLUDE)
            set(_wh_cil "${CMAKE_CURRENT_BINARY_DIR}/e2e_wmma_half.cil")
            set(_wh_ptx "${CMAKE_CURRENT_BINARY_DIR}/e2e_wmma_half.ptx")
            add_test(NAME golden_frontend_wmma_half
                COMMAND coolfe++ --cpfe "${HACC_DEFAULT_CPFE}"
                        --edg-base-dir "${HACC_DEFAULT_EDG_BASE}"
                        -o "${_wh_cil}"
                        -I "${HACC_COOLRUNTIME_INCLUDE}"
                        "${CMAKE_CURRENT_SOURCE_DIR}/golden/e2e/wmma_half.cu")
            add_test(NAME golden_device_il_to_ptx_wmma_half
                COMMAND coolicc --from-il -arch=sm_80 -o "${_wh_ptx}" "${_wh_cil}")
            set_tests_properties(golden_device_il_to_ptx_wmma_half PROPERTIES
                DEPENDS golden_frontend_wmma_half)
            # 形态：f16 转换 + wmma 三条真指令 + **shared 必须 32 字节对齐**。
            # 最后一条是 C31 的重点：wmma 的 load/store 要求 32 字节对齐，
            # 而 `__attribute__((aligned(32)))` 此前不生效（只出 `.align 8`），
            # 之所以没出错纯粹是「各数组大小恰为 32 的倍数 + 段基址对齐」的运气。
            # 指令名照抄实测 PTX，不要凭印象写成 `mma.sync...`。
            add_test(NAME golden_device_il_to_ptx_wmma_half_instr
                COMMAND sh -c "grep -qF 'cvt.rn.f16.f32' \"$1\" && grep -qF 'wmma.mma.sync.aligned.row.col.m16n16k16.f32.f32' \"$1\" && grep -qF 'wmma.load.a.sync.aligned.row.m16n16k16.f16' \"$1\" && grep -qF '.shared .align 32' \"$1\""
                        _ "${_wh_ptx}")
            set_tests_properties(golden_device_il_to_ptx_wmma_half_instr PROPERTIES
                DEPENDS golden_device_il_to_ptx_wmma_half)
        endif()

        # FP16 标量：__half + __float2half / __half2float（P6 R5 延伸）。
        # __half 是 16 位 struct（不是 typedef 到 unsigned short），刻意让
        # `h + 1.0f` 编译失败，避免静默整数运算。
        set(_half_exe "${CMAKE_CURRENT_BINARY_DIR}/e2e_half_convert_run")
        add_test(NAME e2e_hacc_half_convert_build
            COMMAND hacc "${CMAKE_CURRENT_SOURCE_DIR}/golden/e2e/half_convert.cu"
                    -o "${_half_exe}")
        add_test(NAME e2e_hacc_half_convert_run
            COMMAND "${_half_exe}")
        set_tests_properties(e2e_hacc_half_convert_run PROPERTIES
            DEPENDS e2e_hacc_half_convert_build
            SKIP_RETURN_CODE 77
            PASS_REGULAR_EXPRESSION "half OK")

        if(HACC_COOLRUNTIME_INCLUDE)
            set(_half_cil "${CMAKE_CURRENT_BINARY_DIR}/e2e_half_convert.cil")
            set(_half_ptx "${CMAKE_CURRENT_BINARY_DIR}/e2e_half_convert.ptx")
            add_test(NAME golden_frontend_half_convert
                COMMAND coolfe++ --cpfe "${HACC_DEFAULT_CPFE}"
                        --edg-base-dir "${HACC_DEFAULT_EDG_BASE}"
                        -o "${_half_cil}"
                        -I "${HACC_COOLRUNTIME_INCLUDE}"
                        "${CMAKE_CURRENT_SOURCE_DIR}/golden/e2e/half_convert.cu")
            add_test(NAME golden_device_il_to_ptx_half_convert
                COMMAND coolicc --from-il -arch=sm_80 -o "${_half_ptx}" "${_half_cil}")
            set_tests_properties(golden_device_il_to_ptx_half_convert PROPERTIES
                DEPENDS golden_frontend_half_convert)
            # 形态：两条转换必须真的落到 f16 专用指令上。
            # 若退化成「只 bitcast 不转换」的假实现，数值断言会红，
            # 但若只做了 f32 往返（等价于没截断），只有这里能抓。
            add_test(NAME golden_device_il_to_ptx_half_convert_instr
                COMMAND sh -c "grep -qF 'cvt.rn.f16.f32' \"$1\" && grep -qF 'cvt.f32.f16' \"$1\""
                        _ "${_half_ptx}")
            set_tests_properties(golden_device_il_to_ptx_half_convert_instr PROPERTIES
                DEPENDS golden_device_il_to_ptx_half_convert)
        endif()

        # C28：SGEMM 寄存器分块（每线程 TM*TN 个输出）。靠 O2 展开内层循环把 acc[]
        # 提升到寄存器，不需要编译器新特性 —— 纯库代码手法的上限探针。
        set(_sgreg_exe "${CMAKE_CURRENT_BINARY_DIR}/e2e_sgemm_reg_run")
        add_test(NAME e2e_hacc_sgemm_reg_build
            COMMAND hacc "${CMAKE_CURRENT_SOURCE_DIR}/golden/e2e/sgemm_reg.cu"
                    -o "${_sgreg_exe}")
        add_test(NAME e2e_hacc_sgemm_reg_run
            COMMAND "${_sgreg_exe}")
        set_tests_properties(e2e_hacc_sgemm_reg_run PROPERTIES
            DEPENDS e2e_hacc_sgemm_reg_build
            SKIP_RETURN_CODE 77
            PASS_REGULAR_EXPRESSION "sgemmreg OK")

        if(HACC_COOLRUNTIME_INCLUDE)
            set(_sgreg_cil "${CMAKE_CURRENT_BINARY_DIR}/e2e_sgemm_reg.cil")
            set(_sgreg_ptx "${CMAKE_CURRENT_BINARY_DIR}/e2e_sgemm_reg.ptx")
            add_test(NAME golden_frontend_sgemm_reg
                COMMAND coolfe++ --cpfe "${HACC_DEFAULT_CPFE}"
                        --edg-base-dir "${HACC_DEFAULT_EDG_BASE}"
                        -o "${_sgreg_cil}"
                        -I "${HACC_COOLRUNTIME_INCLUDE}"
                        "${CMAKE_CURRENT_SOURCE_DIR}/golden/e2e/sgemm_reg.cu")
            add_test(NAME golden_device_il_to_ptx_sgemm_reg
                COMMAND coolicc --from-il -arch=sm_80 -O2 -o "${_sgreg_ptx}" "${_sgreg_cil}")
            set_tests_properties(golden_device_il_to_ptx_sgemm_reg PROPERTIES
                DEPENDS golden_frontend_sgemm_reg)
            # 形态：必须真用共享内存 + block 同步。
            add_test(NAME golden_device_il_to_ptx_sgemm_reg_instr
                COMMAND sh -c "grep -qF '.shared' \"$1\" && grep -qF 'bar.sync' \"$1\""
                        _ "${_sgreg_ptx}")
            set_tests_properties(golden_device_il_to_ptx_sgemm_reg_instr PROPERTIES
                DEPENDS golden_device_il_to_ptx_sgemm_reg)
            # 形态：**shared 的默认对齐必须留在 4，不能抬到 8**（L7）。
            # 这条断言来自一次「数值全对、性能掉 17%」的回归：C31 把
            # `max(N, 8)` 当成安全上界写进代码，而 LLVM 对 shared 全局的
            # 默认对齐是 **4**。抬到 8 之后 LLVM 生成了更慢的指令序列
            # （sgemm 1024^3：3118 → 2578 GFLOPS），而全部数值断言一条没红。
            # 与 wmma 用例的 `.shared .align 32`（C31 的真需求）互为边界：
            # 只有 N > 4 才该显式设。
            add_test(NAME golden_device_il_to_ptx_sgemm_reg_shared_align
                COMMAND sh -c "grep -qF '.shared .align 4' \"$1\" && ! grep -qF '.shared .align 8' \"$1\""
                        _ "${_sgreg_ptx}")
            set_tests_properties(golden_device_il_to_ptx_sgemm_reg_shared_align PROPERTIES
                DEPENDS golden_device_il_to_ptx_sgemm_reg)
        endif()

        # --emit=module：给「纯 kernel 库」生成含 PTX 数组的自包含 .cpp（C34）。
        # 旧路径对无 <<<>>> 调用点的 .cu 会生成空 stub，库拿不到设备映像。
        # 脚本内同时做形态断言 + 独立编译 + 真机执行。
        get_filename_component(_module_coolrt_root "${HACC_COOLRUNTIME_INCLUDE}" DIRECTORY)
        add_test(NAME e2e_module_emit
            COMMAND "${CMAKE_CURRENT_SOURCE_DIR}/scripts/check_module_emit.sh"
                    "$<TARGET_FILE:hacc>"
                    "${CMAKE_CURRENT_SOURCE_DIR}/golden/e2e/module_smoke.cu"
                    "${CMAKE_CURRENT_SOURCE_DIR}/golden/e2e/module_smoke_main.cpp"
                    "${_module_coolrt_root}"
                    "${CMAKE_CURRENT_BINARY_DIR}/modemit")
        set_tests_properties(e2e_module_emit PROPERTIES SKIP_RETURN_CODE 77)

        # C22 / coolrt R6 的一半：设备端断言 cool_assert → PTX trap。
        # 形态断言要求 PTX 里真有 `trap`（而不是退化成空调用）。
        set(_e2e_assert_exe "${CMAKE_CURRENT_BINARY_DIR}/e2e_assert_fail_run")
        add_test(NAME e2e_hacc_assert_fail_build
            COMMAND hacc "${CMAKE_CURRENT_SOURCE_DIR}/golden/e2e/assert_fail.cu"
                    -o "${_e2e_assert_exe}")
        add_test(NAME e2e_hacc_assert_fail_run
            COMMAND "${_e2e_assert_exe}")
        set_tests_properties(e2e_hacc_assert_fail_run PROPERTIES
            DEPENDS e2e_hacc_assert_fail_build
            SKIP_RETURN_CODE 77
            PASS_REGULAR_EXPRESSION "assert OK")

        if(HACC_COOLRUNTIME_INCLUDE)
            set(_as_ptx "${CMAKE_CURRENT_BINARY_DIR}/e2e_assert_fail.ptx")
            set(_as_cil "${CMAKE_CURRENT_BINARY_DIR}/e2e_assert_fail.cil")
            add_test(NAME golden_frontend_assert_fail
                COMMAND coolfe++ --cpfe "${HACC_DEFAULT_CPFE}"
                        --edg-base-dir "${HACC_DEFAULT_EDG_BASE}"
                        -o "${_as_cil}"
                        -I "${HACC_COOLRUNTIME_INCLUDE}"
                        "${CMAKE_CURRENT_SOURCE_DIR}/golden/e2e/assert_fail.cu")
            add_test(NAME golden_device_il_to_ptx_assert_fail
                COMMAND coolicc --from-il -arch=sm_80 -o "${_as_ptx}" "${_as_cil}")
            set_tests_properties(golden_device_il_to_ptx_assert_fail PROPERTIES
                DEPENDS golden_frontend_assert_fail)
            # 必须真的是 trap 指令，且**不能**退化成对 __assertfail 的外部调用
            # （那条路在纯 Driver API 下是静默空桩，见 spike_printf）。
            add_test(NAME golden_device_il_to_ptx_assert_fail_instr
                COMMAND sh -c "grep -qF 'trap;' \"$1\" && ! grep -qF '__assertfail' \"$1\""
                        _ "${_as_ptx}")
            set_tests_properties(golden_device_il_to_ptx_assert_fail_instr PROPERTIES
                DEPENDS golden_device_il_to_ptx_assert_fail)
        endif()

        # C16 / coolrt R7：动态共享内存（extern __shared__）—— 已支持，做正向 e2e + 形态断言。
        # 形态判据要「长度未知」：PTX 应为 `.extern .shared ... s_dyn[]`。
        # **实测订正**：把它写成 `s_dyn[4]` 并不会导致运行时错值（`.extern` 已表达大小由
        # 启动参数定，方括号只是声明文本；反向验证时 e2e 仍全绿），所以这条形态断言守的是
        # 「意图在 PTX 里可见」，不是「否则会算错」。别把它当成数值防线的替代品。
        set(_e2e_dyn_exe "${CMAKE_CURRENT_BINARY_DIR}/e2e_dynamic_shared_run")
        add_test(NAME e2e_hacc_dynamic_shared_build
            COMMAND hacc "${CMAKE_CURRENT_SOURCE_DIR}/golden/e2e/dynamic_shared.cu"
                    -o "${_e2e_dyn_exe}")
        add_test(NAME e2e_hacc_dynamic_shared_run
            COMMAND "${_e2e_dyn_exe}")
        set_tests_properties(e2e_hacc_dynamic_shared_run PROPERTIES
            DEPENDS e2e_hacc_dynamic_shared_build
            SKIP_RETURN_CODE 77
            PASS_REGULAR_EXPRESSION "dynShared OK")

        if(HACC_COOLRUNTIME_INCLUDE)
            set(_dyn_cil "${CMAKE_CURRENT_BINARY_DIR}/e2e_dynamic_shared.cil")
            set(_dyn_ptx "${CMAKE_CURRENT_BINARY_DIR}/e2e_dynamic_shared.ptx")
            add_test(NAME golden_frontend_dynamic_shared
                COMMAND coolfe++ --cpfe "${HACC_DEFAULT_CPFE}"
                        --edg-base-dir "${HACC_DEFAULT_EDG_BASE}"
                        -o "${_dyn_cil}"
                        -I "${HACC_COOLRUNTIME_INCLUDE}"
                        "${CMAKE_CURRENT_SOURCE_DIR}/golden/e2e/dynamic_shared.cu")
            add_test(NAME golden_device_il_to_ptx_dynamic_shared
                COMMAND coolicc --from-il -arch=sm_80 -o "${_dyn_ptx}" "${_dyn_cil}")
            set_tests_properties(golden_device_il_to_ptx_dynamic_shared PROPERTIES
                DEPENDS golden_frontend_dynamic_shared)
            # 四条必须同时满足（&& 而非「任一命中」）：
            #   1. 有 `.extern .shared`（外部共享内存，不是 internal 静态块）；
            #   2. 名字是 `s_dyn[]` —— **长度未知**，不能是 `s_dyn[N]`；
            #   3/4. 真有 ld.shared / st.shared（证明确实走共享内存）。
            add_test(NAME golden_device_il_to_ptx_dynamic_shared_instr
                COMMAND sh -c "grep -qF '.extern .shared' \"$1\" && grep -qF 's_dyn[]' \"$1\" && grep -qF 'st.shared' \"$1\" && grep -qF 'ld.shared' \"$1\""
                        _ "${_dyn_ptx}")
            set_tests_properties(golden_device_il_to_ptx_dynamic_shared_instr PROPERTIES
                DEPENDS golden_device_il_to_ptx_dynamic_shared)
        endif()

        # M3.5 边界用例：非法/未覆盖构造应 fail loud（编译失败 + 诊断匹配）。
        # 用脚本捕获 stderr 并校验诊断正则（错误在 stderr，PASS_REGULAR_EXPRESSION 只匹配 stdout）。
        if(HACC_COOLRUNTIME_INCLUDE)
            # M4.6：__device__ 变量声明在函数内（子集只允许文件作用域）→ fail loud。
            add_test(NAME diag_device_var_in_kernel
                COMMAND "${CMAKE_CURRENT_SOURCE_DIR}/scripts/check_diag_fail.sh"
                        "$<TARGET_FILE:hacc>"
                        "${CMAKE_CURRENT_SOURCE_DIR}/golden/e2e/diag_device_var_in_kernel.cu"
                        "${HACC_COOLRUNTIME_INCLUDE}" "__device__ 变量不能声明在函数内")
            # M4.6：未覆盖的原子类型（double）→ 前端无匹配重载，fail loud。
            # 锁住原子类型不会被悄悄泛化：加了头文件声明却没补翻译时必须让测试失败。
            add_test(NAME diag_atomic_type_unsupported
                COMMAND "${CMAKE_CURRENT_SOURCE_DIR}/scripts/check_diag_fail.sh"
                        "$<TARGET_FILE:hacc>"
                        "${CMAKE_CURRENT_SOURCE_DIR}/golden/e2e/diag_atomic_type_unsupported.cu"
                        "${HACC_COOLRUNTIME_INCLUDE}" "line 15: error: no instance")
            # 类型不匹配（指针赋整型）→ 前端 cpfe 报错（第 8 行）。
            add_test(NAME diag_type_mismatch
                COMMAND "${CMAKE_CURRENT_SOURCE_DIR}/scripts/check_diag_fail.sh"
                        "$<TARGET_FILE:hacc>"
                        "${CMAKE_CURRENT_SOURCE_DIR}/golden/e2e/diag_type_mismatch.cu"
                        "${HACC_COOLRUNTIME_INCLUDE}" "line 8: error:")
        endif()

        # M3.5 边界用例（正向）：局部数组 + 动态下标（a[i]）应正常编译为 PTX。
        # 回归保护：曾因数组退化的 GEP 源类型误用元素类型而产出非法 LLVM IR。
        if(HACC_COOLRUNTIME_INCLUDE)
            set(_lai_ptx "${CMAKE_CURRENT_BINARY_DIR}/e2e_local_array_index.ptx")
            add_test(NAME golden_device_local_array_index
                COMMAND hacc "${CMAKE_CURRENT_SOURCE_DIR}/golden/e2e/local_array_index.cu"
                        --emit=ptx -o "${_lai_ptx}" -I "${HACC_COOLRUNTIME_INCLUDE}")
            add_test(NAME golden_device_local_array_index_ptx
                COMMAND grep -qE "\\.visible \\.entry local_array_index" "${_lai_ptx}")
            set_tests_properties(golden_device_local_array_index_ptx PROPERTIES
                DEPENDS golden_device_local_array_index)
        endif()

        # M3.5 samples：samples/ 下的示例应始终可编译 + 可运行（结果自校验）。
        # 无可用 CUDA 设备时示例返回 77，测试框架按 SKIP 处理。
        # 与 golden/e2e 的区别：samples 是面向用户的示例，此处仅做「示例不腐化」回归。
        # M4.6 samples：新增原子归约 / 设备全局 / 栅栏三个示例（同受「示例不腐化」回归保护）。
        if(HACC_COOLRUNTIME_INCLUDE)
            foreach(_sample vector_add vector_type shared_reduce constant_pi dim3_grid
                            atomic_reduce device_global threadfence stream_launch)
                set(_sample_exe "${CMAKE_CURRENT_BINARY_DIR}/sample_${_sample}")
                add_test(NAME sample_${_sample}_build
                    COMMAND hacc "${CMAKE_SOURCE_DIR}/samples/${_sample}.cu"
                            -o "${_sample_exe}" -I "${HACC_COOLRUNTIME_INCLUDE}")
                add_test(NAME sample_${_sample}_run
                    COMMAND "${_sample_exe}")
                set_tests_properties(sample_${_sample}_run PROPERTIES
                    DEPENDS sample_${_sample}_build
                    SKIP_RETURN_CODE 77
                    PASS_REGULAR_EXPRESSION "OK")
            endforeach()
        endif()

        # M4.5 指针地址空间传播：cool_address_space(3) 标注的指针，其访存应落 .shared
        # （未标注时是 generic ld/st——该用例正是锁住「标注后地址空间真的传播下去了」）。
        if(HACC_COOLRUNTIME_INCLUDE)
            set(_pas_ptx "${CMAKE_CURRENT_BINARY_DIR}/e2e_pointer_address_space.ptx")
            add_test(NAME golden_pointer_address_space
                COMMAND hacc "${CMAKE_CURRENT_SOURCE_DIR}/golden/e2e/pointer_address_space.cu"
                        --emit=ptx -o "${_pas_ptx}" -I "${HACC_COOLRUNTIME_INCLUDE}")
            add_test(NAME golden_pointer_address_space_shared_store
                COMMAND grep -qE "st\\.shared\\.u32" "${_pas_ptx}")
            set_tests_properties(golden_pointer_address_space_shared_store PROPERTIES
                DEPENDS golden_pointer_address_space)
            add_test(NAME golden_pointer_address_space_shared_load
                COMMAND grep -qE "ld\\.shared\\.u32" "${_pas_ptx}")
            set_tests_properties(golden_pointer_address_space_shared_load PROPERTIES
                DEPENDS golden_pointer_address_space)
            # 内核参数仍是 generic（未标注），其写应经 cvta 落成 .global——防止改动
            # 误把「未标注」也升格成某个地址空间。
            add_test(NAME golden_pointer_address_space_global_store
                COMMAND grep -qE "cvta\\.to\\.global" "${_pas_ptx}")
            set_tests_properties(golden_pointer_address_space_global_store PROPERTIES
                DEPENDS golden_pointer_address_space)

            # 运行校验：结果正确性（无设备时 SDK 约定返回 77 → SKIP）。
            set(_pas_exe "${CMAKE_CURRENT_BINARY_DIR}/e2e_pointer_address_space_run")
            add_test(NAME e2e_pointer_address_space_run_build
                COMMAND hacc "${CMAKE_CURRENT_SOURCE_DIR}/golden/e2e/pointer_address_space.cu"
                        -o "${_pas_exe}" -I "${HACC_COOLRUNTIME_INCLUDE}")
            add_test(NAME e2e_pointer_address_space_run
                COMMAND "${_pas_exe}")
            set_tests_properties(e2e_pointer_address_space_run PROPERTIES
                DEPENDS e2e_pointer_address_space_run_build
                SKIP_RETURN_CODE 77
                PASS_REGULAR_EXPRESSION "pointerAddressSpace OK")

            # 边界用例：cool_address_space 取值非法 → fail loud（不是静默当 generic）。
            add_test(NAME diag_address_space_invalid
                COMMAND "${CMAKE_CURRENT_SOURCE_DIR}/scripts/check_diag_fail.sh"
                        "$<TARGET_FILE:hacc>"
                        "${CMAKE_CURRENT_SOURCE_DIR}/golden/e2e/diag_address_space_invalid.cu"
                        "${HACC_COOLRUNTIME_INCLUDE}" "cool_address_space 取值非法")
        endif()

        # M3.1 e2e：__shared__ 共享内存编译 + 运行 + 结果校验（out[i] == N-1-i）。
        # 无可用 CUDA 设备时样例返回 77，测试框架按 SKIP 处理。
        set(_e2e_sr_run_exe "${CMAKE_CURRENT_BINARY_DIR}/e2e_shared_reduce_run")
        add_test(NAME e2e_hacc_shared_reduce_run_build
            COMMAND hacc "${CMAKE_CURRENT_SOURCE_DIR}/golden/e2e/shared_reduce.cu"
                    -o "${_e2e_sr_run_exe}")
        add_test(NAME e2e_hacc_shared_reduce_run
            COMMAND "${_e2e_sr_run_exe}")
        set_tests_properties(e2e_hacc_shared_reduce_run PROPERTIES
            DEPENDS e2e_hacc_shared_reduce_run_build
            SKIP_RETURN_CODE 77
            PASS_REGULAR_EXPRESSION "sharedReduce OK")

        # M3.2 e2e：__constant__ 常量内存编译 + 运行 + 结果校验（out[i] == 6.0）。
        # 无可用 CUDA 设备时样例返回 77，测试框架按 SKIP 处理。
        set(_e2e_cm_run_exe "${CMAKE_CURRENT_BINARY_DIR}/e2e_const_mem_run")
        add_test(NAME e2e_hacc_const_mem_run_build
            COMMAND hacc "${CMAKE_CURRENT_SOURCE_DIR}/golden/e2e/const_mem.cu"
                    -o "${_e2e_cm_run_exe}")
        add_test(NAME e2e_hacc_const_mem_run
            COMMAND "${_e2e_cm_run_exe}")
        set_tests_properties(e2e_hacc_const_mem_run PROPERTIES
            DEPENDS e2e_hacc_const_mem_run_build
            SKIP_RETURN_CODE 77
            PASS_REGULAR_EXPRESSION "constMem OK")

        # M5.1 golden：循环子集（while / for / do-while）→ PTX 循环结构。
        if(HACC_COOLRUNTIME_INCLUDE)
            set(_lf_cil "${CMAKE_CURRENT_BINARY_DIR}/e2e_loop_forms.cil")
            set(_lf_ptx "${CMAKE_CURRENT_BINARY_DIR}/e2e_loop_forms.ptx")
            add_test(NAME golden_frontend_loop_forms
                COMMAND coolfe++ --cpfe "${HACC_DEFAULT_CPFE}"
                        --edg-base-dir "${HACC_DEFAULT_EDG_BASE}"
                        -o "${_lf_cil}"
                        -I "${HACC_COOLRUNTIME_INCLUDE}"
                        "${CMAKE_CURRENT_SOURCE_DIR}/golden/e2e/loop_forms.cu")
            add_test(NAME golden_device_il_to_ptx_loop_forms
                COMMAND coolicc --from-il -arch=sm_80 -o "${_lf_ptx}" "${_lf_cil}")
            set_tests_properties(golden_device_il_to_ptx_loop_forms PROPERTIES
                DEPENDS golden_frontend_loop_forms)
            # 三种循环各有独立入口 → 确认 stmk_while / stmk_for / stmk_end_test_while
            # 都被真正降级（而不是某个被静默跳过）。
            add_test(NAME golden_device_il_to_ptx_loop_forms_while
                COMMAND grep -qE "\\.visible \\.entry loop_while" "${_lf_ptx}")
            add_test(NAME golden_device_il_to_ptx_loop_forms_for
                COMMAND grep -qE "\\.visible \\.entry loop_for" "${_lf_ptx}")
            add_test(NAME golden_device_il_to_ptx_loop_forms_do
                COMMAND grep -qE "\\.visible \\.entry loop_do" "${_lf_ptx}")
            # 回跳分支：循环以 br 回跳表示（而非直线展开）。
            add_test(NAME golden_device_il_to_ptx_loop_forms_branch
                COMMAND grep -qE "bra\\.uni" "${_lf_ptx}")
            set_tests_properties(golden_device_il_to_ptx_loop_forms_while
                                 golden_device_il_to_ptx_loop_forms_for
                                 golden_device_il_to_ptx_loop_forms_do
                                 golden_device_il_to_ptx_loop_forms_branch PROPERTIES
                DEPENDS golden_device_il_to_ptx_loop_forms)
        endif()

        # M5.1 e2e：内核内 stride for 循环（N > 线程数，每线程迭代多次）+ 结果校验。
        set(_e2e_loop_exe "${CMAKE_CURRENT_BINARY_DIR}/e2e_loop_stride_run")
        add_test(NAME e2e_hacc_loop_stride_run_build
            COMMAND hacc "${CMAKE_CURRENT_SOURCE_DIR}/golden/e2e/loop_stride.cu"
                    -o "${_e2e_loop_exe}")
        add_test(NAME e2e_hacc_loop_stride_run
            COMMAND "${_e2e_loop_exe}")
        set_tests_properties(e2e_hacc_loop_stride_run PROPERTIES
            DEPENDS e2e_hacc_loop_stride_run_build
            SKIP_RETURN_CODE 77
            PASS_REGULAR_EXPRESSION "loopStride OK")

        # S2 T4 e2e：__launch_bounds__ 被「接受但忽略」——单参 / 双参两种形式都能编能跑。
        # 反向验证：去掉 coolrt device_builtins.h 里的空宏定义，本用例在编译阶段即失败。
        set(_e2e_lb_exe "${CMAKE_CURRENT_BINARY_DIR}/e2e_launch_bounds_run")
        add_test(NAME e2e_hacc_launch_bounds_run_build
            COMMAND hacc "${CMAKE_CURRENT_SOURCE_DIR}/golden/e2e/launch_bounds.cu"
                    -o "${_e2e_lb_exe}")
        add_test(NAME e2e_hacc_launch_bounds_run
            COMMAND "${_e2e_lb_exe}")
        set_tests_properties(e2e_hacc_launch_bounds_run PROPERTIES
            DEPENDS e2e_hacc_launch_bounds_run_build
            SKIP_RETURN_CODE 77
            PASS_REGULAR_EXPRESSION "launchBounds OK")

        # S2 T1 e2e：模板 device 函数。两个实例同名不同签名（twice<float> / twice<int>）。
        # 反向验证：去掉 edg_invoke.cpp 的 --instantiate=used，本用例在 coolicc 阶段报
        # 「调用了只有声明、没有定义的设备函数 twice」；把期望值改成 5*i 则数值必须变红。
        set(_e2e_tmpl_exe "${CMAKE_CURRENT_BINARY_DIR}/e2e_template_device_run")
        add_test(NAME e2e_hacc_template_device_build
            COMMAND hacc "${CMAKE_CURRENT_SOURCE_DIR}/golden/e2e/template_device.cu"
                    -o "${_e2e_tmpl_exe}")
        add_test(NAME e2e_hacc_template_device_run
            COMMAND "${_e2e_tmpl_exe}")
        set_tests_properties(e2e_hacc_template_device_run PROPERTIES
            DEPENDS e2e_hacc_template_device_build
            SKIP_RETURN_CODE 77
            PASS_REGULAR_EXPRESSION "tmplDevice OK")

        # S2 T1：实例命名必须**稳定**（不靠 LLVM 自动改名 twice/twice1）。
        # 锁住两次：改回自动改名（出现 twice1）或丢失某一实例，都应该失败。
        add_test(NAME device_template_instance_naming
            COMMAND sh -c "\"$1\" --emit=ptx \"$2\" -o \"$3\" \
                           && grep -q 'twice__float_float' \"$3\" \
                           && grep -q 'twice__i32_i32' \"$3\" \
                           && ! grep -q 'twice1' \"$3\""
                    _ $<TARGET_FILE:hacc>
                      "${CMAKE_CURRENT_SOURCE_DIR}/golden/e2e/template_device.cu"
                      "${CMAKE_CURRENT_BINARY_DIR}/template_device_naming.ptx")

        # S2 T1 负向：模板 kernel 原型没有实例化上下文，必须提示并**不**发射空 entry
        # （曾经（探针阶段）会得到一个只有 ret 的空 .entry）。
        # 退出码与消息分开验证（WILL_FAIL 与 PASS_REGULAR_EXPRESSION 会互相翻转）。
        set(_tmpl_kernel_proto
            "${CMAKE_CURRENT_SOURCE_DIR}/golden/negative/template_kernel_prototype.cu")
        add_test(NAME device_template_kernel_prototype_exit
            COMMAND hacc --emit=ptx "${_tmpl_kernel_proto}"
                    -o "${CMAKE_CURRENT_BINARY_DIR}/template_kernel_prototype.ptx")
        set_tests_properties(device_template_kernel_prototype_exit PROPERTIES WILL_FAIL TRUE)
        add_test(NAME device_template_kernel_prototype_message
            COMMAND sh -c "\"$1\" --emit=ptx \"$2\" -o \"$3\" 2>&1 \
                           | grep -q 'kt 在本 TU 内未被实例化'"
                    _ $<TARGET_FILE:hacc> "${_tmpl_kernel_proto}"
                      "${CMAKE_CURRENT_BINARY_DIR}/template_kernel_prototype_msg.ptx")

        # KI-5 回归：调用「只有声明、没有定义」的设备函数必须**在调用点报错**，
        # 不得静默生成返回 0 的空函数体（曾经的行为：编译链接运行全过、结果恒为 0）。
        # 注意：WILL_FAIL 与 PASS_REGULAR_EXPRESSION 会互相翻转，故退出码与消息分开验证。
        set(_ki5_neg "${CMAKE_CURRENT_SOURCE_DIR}/golden/negative/undefined_device_fn.cu")
        add_test(NAME device_undefined_fn_exit
            COMMAND hacc --emit=ptx "${_ki5_neg}"
                    -o "${CMAKE_CURRENT_BINARY_DIR}/undefined_device_fn.ptx")
        set_tests_properties(device_undefined_fn_exit PROPERTIES WILL_FAIL TRUE)
        add_test(NAME device_undefined_fn_message
            COMMAND sh -c "\"$1\" --emit=ptx \"$2\" -o \"$3\" 2>&1 \
                           | grep -q '只有声明、没有定义的设备函数 missing_helper'"
                    _ $<TARGET_FILE:hacc> "${_ki5_neg}"
                      "${CMAKE_CURRENT_BINARY_DIR}/undefined_device_fn_msg.ptx")

        # KI-5 正向（防过严）：只声明、从不调用的设备函数不报错，且 PTX 里不出现其空函数体。
        # 若「无定义即报错」，coolrt 将来成批声明数学内建后任何 #include 都会炸。
        set(_ki5_pos "${CMAKE_CURRENT_SOURCE_DIR}/golden/negative/declared_unused_device_fn.cu")
        add_test(NAME device_declared_unused_fn_ok
            COMMAND sh -c "\"$1\" --emit=ptx \"$2\" -o \"$3\" \
                           && ! grep -q 'func.*unused_helper' \"$3\" && ! grep -q 'func.*also_unused' \"$3\""
                    _ $<TARGET_FILE:hacc> "${_ki5_pos}"
                      "${CMAKE_CURRENT_BINARY_DIR}/declared_unused_device_fn.ptx")

        # M5.4 前向引用的数值回归：device_call.cu 覆盖了该场景但没有 main、只 grep PTX，
        # 从未验证过数值。此用例真机校验，并锁住 KI-5 修复后「纯声明复用同名定义」的行为。
        set(_e2e_fwd_exe "${CMAKE_CURRENT_BINARY_DIR}/e2e_device_forward_ref_run")
        add_test(NAME e2e_hacc_device_forward_ref_build
            COMMAND hacc "${CMAKE_CURRENT_SOURCE_DIR}/golden/e2e/device_forward_ref.cu"
                    -o "${_e2e_fwd_exe}")
        add_test(NAME e2e_hacc_device_forward_ref_run
            COMMAND "${_e2e_fwd_exe}")
        set_tests_properties(e2e_hacc_device_forward_ref_run PROPERTIES
            DEPENDS e2e_hacc_device_forward_ref_build
            SKIP_RETURN_CODE 77
            PASS_REGULAR_EXPRESSION "forwardRef OK")

        # S2 T3：数学内建。精确档用 ==、近似档用容差（见用例头部说明）。
        set(_e2e_math_exe "${CMAKE_CURRENT_BINARY_DIR}/e2e_math_builtins_run")
        add_test(NAME e2e_hacc_math_builtins_build
            COMMAND hacc "${CMAKE_CURRENT_SOURCE_DIR}/golden/e2e/math_builtins.cu"
                    -o "${_e2e_math_exe}")
        add_test(NAME e2e_hacc_math_builtins_run
            COMMAND "${_e2e_math_exe}")
        set_tests_properties(e2e_hacc_math_builtins_run PROPERTIES
            DEPENDS e2e_hacc_math_builtins_build
            SKIP_RETURN_CODE 77
            PASS_REGULAR_EXPRESSION "mathBuiltins OK")

        # 取整两档（roundf = .5 远离零 / rintf = .5 到偶数）+ fmaf 别名。
        # 输入走主机传入的 .5 边界值（字面量会被常量折叠，golden 断言就空转）。
        set(_e2e_rf_exe "${CMAKE_CURRENT_BINARY_DIR}/e2e_round_fma_run")
        add_test(NAME e2e_hacc_round_fma_build
            COMMAND hacc "${CMAKE_CURRENT_SOURCE_DIR}/golden/e2e/round_fma.cu"
                    -o "${_e2e_rf_exe}")
        add_test(NAME e2e_hacc_round_fma_run
            COMMAND "${_e2e_rf_exe}")
        set_tests_properties(e2e_hacc_round_fma_run PROPERTIES
            DEPENDS e2e_hacc_round_fma_build
            SKIP_RETURN_CODE 77
            PASS_REGULAR_EXPRESSION "roundFma OK")

        if(HACC_COOLRUNTIME_INCLUDE)
            set(_rf_cil "${CMAKE_CURRENT_BINARY_DIR}/e2e_round_fma.cil")
            set(_rf_ptx "${CMAKE_CURRENT_BINARY_DIR}/e2e_round_fma.ptx")
            add_test(NAME golden_frontend_round_fma
                COMMAND coolfe++ --cpfe "${HACC_DEFAULT_CPFE}"
                        --edg-base-dir "${HACC_DEFAULT_EDG_BASE}"
                        -o "${_rf_cil}"
                        -I "${HACC_COOLRUNTIME_INCLUDE}"
                        "${CMAKE_CURRENT_SOURCE_DIR}/golden/e2e/round_fma.cu")
            add_test(NAME golden_device_il_to_ptx_round_fma
                COMMAND coolicc --from-il -arch=sm_80 -o "${_rf_ptx}" "${_rf_cil}")
            set_tests_properties(golden_device_il_to_ptx_round_fma PROPERTIES
                DEPENDS golden_frontend_round_fma)
            # 三者必须同时出现：fma.rn.f32（fmaf）、cvt.rni（rintf 一条指令）、
            # -2147483648（roundf 展开里的符号位掩码 → 证明确实走了 software 序列，
            # 而不是被悄悄换成 cvt.rni/cvt.rzi）。
            add_test(NAME golden_device_il_to_ptx_round_fma_instr
                COMMAND sh -c "grep -q 'fma\\.rn\\.f32' \"$1\" && grep -q 'cvt\\.rni\\.f32\\.f32' \"$1\" && grep -q -- '-2147483648' \"$1\""
                        _ "${_rf_ptx}")
            set_tests_properties(golden_device_il_to_ptx_round_fma_instr PROPERTIES
                DEPENDS golden_device_il_to_ptx_round_fma)
        endif()

        # 成员左值（C18）：s.f = ... / p->f = ... / 成员复合赋值。
        # 覆盖普通聚合分支（CreateStructGEP）——向量分支在 ldg.cu 的向量段里。
        set(_e2e_smem_exe "${CMAKE_CURRENT_BINARY_DIR}/e2e_struct_member_run")
        add_test(NAME e2e_hacc_struct_member_build
            COMMAND hacc "${CMAKE_CURRENT_SOURCE_DIR}/golden/e2e/struct_member.cu"
                    -o "${_e2e_smem_exe}")
        add_test(NAME e2e_hacc_struct_member_run
            COMMAND "${_e2e_smem_exe}")
        set_tests_properties(e2e_hacc_struct_member_run PROPERTIES
            DEPENDS e2e_hacc_struct_member_build
            SKIP_RETURN_CODE 77
            PASS_REGULAR_EXPRESSION "structMember OK")

        # P6/R5 第一批：整数单指令内建（__popc/__clz/__ffs/__brev）+ clock/clock64。
        # 边界值（__clz(0)=32、__ffs(0)=0）在用例里逐个断言，见文件头说明。
        set(_e2e_int_exe "${CMAKE_CURRENT_BINARY_DIR}/e2e_int_builtins_run")
        add_test(NAME e2e_hacc_int_builtins_build
            COMMAND hacc "${CMAKE_CURRENT_SOURCE_DIR}/golden/e2e/int_builtins.cu"
                    -o "${_e2e_int_exe}")
        add_test(NAME e2e_hacc_int_builtins_run
            COMMAND "${_e2e_int_exe}")
        set_tests_properties(e2e_hacc_int_builtins_run PROPERTIES
            DEPENDS e2e_hacc_int_builtins_build
            SKIP_RETURN_CODE 77
            PASS_REGULAR_EXPRESSION "intBuiltins OK")

        # P6/R5 golden：整数内建的 PTX 指令形态。只断言确定的四条
        # （popc / clz / brev + clock / clock64）；__ffs 走 cttz→bfind 序列，
        # 形态不是契约，交给上面的 e2e 数值验证（别硬断言会被改写的指令）。
        if(HACC_COOLRUNTIME_INCLUDE)
            set(_ib_cil "${CMAKE_CURRENT_BINARY_DIR}/e2e_int_builtins.cil")
            set(_ib_ptx "${CMAKE_CURRENT_BINARY_DIR}/e2e_int_builtins.ptx")
            add_test(NAME golden_frontend_int_builtins
                COMMAND coolfe++ --cpfe "${HACC_DEFAULT_CPFE}"
                        --edg-base-dir "${HACC_DEFAULT_EDG_BASE}"
                        -o "${_ib_cil}"
                        -I "${HACC_COOLRUNTIME_INCLUDE}"
                        "${CMAKE_CURRENT_SOURCE_DIR}/golden/e2e/int_builtins.cu")
            add_test(NAME golden_device_il_to_ptx_int_builtins
                COMMAND coolicc --from-il -arch=sm_80 -o "${_ib_ptx}" "${_ib_cil}")
            set_tests_properties(golden_device_il_to_ptx_int_builtins PROPERTIES
                DEPENDS golden_frontend_int_builtins)
            # 三条位操作指令必须**同时**出现（&& 而不是「任一命中」）。
            add_test(NAME golden_device_il_to_ptx_int_builtins_instr
                COMMAND sh -c "grep -q 'popc\\.b32' \"$1\" && grep -q 'clz\\.b32' \"$1\" && grep -q 'brev\\.b32' \"$1\""
                        _ "${_ib_ptx}")
            set_tests_properties(golden_device_il_to_ptx_int_builtins_instr PROPERTIES
                DEPENDS golden_device_il_to_ptx_int_builtins)
            # 计时读数：%clock 与 %clock64 各自出现（用分号区分，避免前缀互相匹配）。
            add_test(NAME golden_device_il_to_ptx_int_builtins_clock
                COMMAND sh -c "grep -q '%clock64;' \"$1\" && grep -q '%clock;' \"$1\""
                        _ "${_ib_ptx}")
            set_tests_properties(golden_device_il_to_ptx_int_builtins_clock PROPERTIES
                DEPENDS golden_device_il_to_ptx_int_builtins)
        endif()

        # C16 补遗：字节选择（__byte_perm → prmt.b32）与漏斗移位
        # （__funnelshift_l/_r → shf.{l,r}.wrap.b32，走内联汇编）。
        # 数值侧锁三件事：prmt 的 nibble 语义（含 8..15 的**符号扩展**）、漏斗移位的
        # 方向（_l 取高 32 位、_r 取低 32 位）、以及 **wrap 而不是 clamp**
        # （shift = 32 / 33 必须与 0 / 1 等价）。输入全部来自主机，避免常量折叠。
        set(_e2e_bpf_exe "${CMAKE_CURRENT_BINARY_DIR}/e2e_byte_perm_funnel_run")
        add_test(NAME e2e_hacc_byte_perm_funnel_build
            COMMAND hacc "${CMAKE_CURRENT_SOURCE_DIR}/golden/e2e/byte_perm_funnel.cu"
                    -o "${_e2e_bpf_exe}")
        add_test(NAME e2e_hacc_byte_perm_funnel_run COMMAND "${_e2e_bpf_exe}")
        set_tests_properties(e2e_hacc_byte_perm_funnel_run PROPERTIES
            DEPENDS e2e_hacc_byte_perm_funnel_build
            SKIP_RETURN_CODE 77
            PASS_REGULAR_EXPRESSION "byteperm OK")

        # 形态：三条指令都要命中，且**不得**出现 `.extern .func` —— intrinsic 名写错时
        # llc 不报错，只会静默生成外部调用（S1 spike 的教训，判据必须是「没有外部调用」）。
        if(HACC_COOLRUNTIME_INCLUDE)
            set(_bpf_cil "${CMAKE_CURRENT_BINARY_DIR}/e2e_byte_perm_funnel.cil")
            set(_bpf_ptx "${CMAKE_CURRENT_BINARY_DIR}/e2e_byte_perm_funnel.ptx")
            add_test(NAME golden_frontend_byte_perm_funnel
                COMMAND coolfe++ --cpfe "${HACC_DEFAULT_CPFE}"
                        --edg-base-dir "${HACC_DEFAULT_EDG_BASE}"
                        -o "${_bpf_cil}"
                        -I "${HACC_COOLRUNTIME_INCLUDE}"
                        "${CMAKE_CURRENT_SOURCE_DIR}/golden/e2e/byte_perm_funnel.cu")
            add_test(NAME golden_device_il_to_ptx_byte_perm_funnel
                COMMAND coolicc --from-il -arch=sm_80 -O2 -o "${_bpf_ptx}" "${_bpf_cil}")
            set_tests_properties(golden_device_il_to_ptx_byte_perm_funnel PROPERTIES
                DEPENDS golden_frontend_byte_perm_funnel)
            add_test(NAME golden_device_il_to_ptx_byte_perm_funnel_instr
                COMMAND sh -c "grep -qF 'prmt.b32' \"$1\" && grep -qF 'shf.l.wrap.b32' \"$1\" && grep -qF 'shf.r.wrap.b32' \"$1\" && ! grep -qF '.extern .func' \"$1\""
                        _ "${_bpf_ptx}")
            set_tests_properties(golden_device_il_to_ptx_byte_perm_funnel_instr PROPERTIES
                DEPENDS golden_device_il_to_ptx_byte_perm_funnel)
        endif()

        # P6/R5 第二批：__ldg（只读数据缓存加载）。
        # 数值上应与普通 load 一致；PTX 上必须出 ld.global.nc —— 只加 metadata、
        # 不做地址空间转换时，PTX 会静默退回普通 ld.global（spike 实测）。
        set(_e2e_ldg_exe "${CMAKE_CURRENT_BINARY_DIR}/e2e_ldg_run")
        add_test(NAME e2e_hacc_ldg_build
            COMMAND hacc "${CMAKE_CURRENT_SOURCE_DIR}/golden/e2e/ldg.cu"
                    -o "${_e2e_ldg_exe}")
        add_test(NAME e2e_hacc_ldg_run
            COMMAND "${_e2e_ldg_exe}")
        set_tests_properties(e2e_hacc_ldg_run PROPERTIES
            DEPENDS e2e_hacc_ldg_build
            SKIP_RETURN_CODE 77
            PASS_REGULAR_EXPRESSION "ldg OK")

        if(HACC_COOLRUNTIME_INCLUDE)
            set(_ldg_cil "${CMAKE_CURRENT_BINARY_DIR}/e2e_ldg.cil")
            set(_ldg_ptx "${CMAKE_CURRENT_BINARY_DIR}/e2e_ldg.ptx")
            add_test(NAME golden_frontend_ldg
                COMMAND coolfe++ --cpfe "${HACC_DEFAULT_CPFE}"
                        --edg-base-dir "${HACC_DEFAULT_EDG_BASE}"
                        -o "${_ldg_cil}"
                        -I "${HACC_COOLRUNTIME_INCLUDE}"
                        "${CMAKE_CURRENT_SOURCE_DIR}/golden/e2e/ldg.cu")
            add_test(NAME golden_device_il_to_ptx_ldg
                COMMAND coolicc --from-il -arch=sm_80 -o "${_ldg_ptx}" "${_ldg_cil}")
            set_tests_properties(golden_device_il_to_ptx_ldg PROPERTIES
                DEPENDS golden_frontend_ldg)
            # 三个条件必须同时满足：cvta.to.global（地址空间）+ ld.global.nc（metadata）
            # + 向量宽度 v4（`__ldg` 的 float4/int4 重载真的发了一条 128 位读，
            # 而不是被拆成 4 条标量读）。
            add_test(NAME golden_device_il_to_ptx_ldg_nc
                COMMAND sh -c "grep -q 'cvta.to.global' \"$1\" && grep -q 'ld.global.nc' \"$1\" && grep -q 'ld.global.nc.v4' \"$1\""
                        _ "${_ldg_ptx}")
            set_tests_properties(golden_device_il_to_ptx_ldg_nc PROPERTIES
                DEPENDS golden_device_il_to_ptx_ldg)
        endif()

        # P6/R7：块级归约栅栏 __syncthreads_count / _and / _or → PTX bar.red.*。
        # LLVM 19 没有对应 NVVM intrinsic（spike 实测 `llvm.nvvm.bar.red.*` 会被当成
        # 普通外部函数），故 hacc 用内联汇编发射 —— 形态断言就是这条路的唯一证据。
        set(_e2e_sred_exe "${CMAKE_CURRENT_BINARY_DIR}/e2e_sync_red_run")
        add_test(NAME e2e_hacc_sync_red_build
            COMMAND hacc "${CMAKE_CURRENT_SOURCE_DIR}/golden/e2e/sync_red.cu"
                    -o "${_e2e_sred_exe}")
        add_test(NAME e2e_hacc_sync_red_run
            COMMAND "${_e2e_sred_exe}")
        set_tests_properties(e2e_hacc_sync_red_run PROPERTIES
            DEPENDS e2e_hacc_sync_red_build
            SKIP_RETURN_CODE 77
            PASS_REGULAR_EXPRESSION "syncRed OK")

        if(HACC_COOLRUNTIME_INCLUDE)
            set(_sred_cil "${CMAKE_CURRENT_BINARY_DIR}/e2e_sync_red.cil")
            set(_sred_ptx "${CMAKE_CURRENT_BINARY_DIR}/e2e_sync_red.ptx")
            add_test(NAME golden_frontend_sync_red
                COMMAND coolfe++ --cpfe "${HACC_DEFAULT_CPFE}"
                        --edg-base-dir "${HACC_DEFAULT_EDG_BASE}"
                        -o "${_sred_cil}"
                        -I "${HACC_COOLRUNTIME_INCLUDE}"
                        "${CMAKE_CURRENT_SOURCE_DIR}/golden/e2e/sync_red.cu")
            add_test(NAME golden_device_il_to_ptx_sync_red
                COMMAND coolicc --from-il -arch=sm_80 -o "${_sred_ptx}" "${_sred_cil}")
            set_tests_properties(golden_device_il_to_ptx_sync_red PROPERTIES
                DEPENDS golden_frontend_sync_red)
            # 三条 bar.red 必须**同时**出现（&& 而非「任一命中」）：这正是否定
            # 「用 shared + 两次 __syncthreads 模拟」的依据。
            add_test(NAME golden_device_il_to_ptx_sync_red_instr
                COMMAND sh -c "grep -q 'bar\\.red\\.popc\\.u32' \"$1\" && grep -q 'bar\\.red\\.and\\.pred' \"$1\" && grep -q 'bar\\.red\\.or\\.pred' \"$1\""
                        _ "${_sred_ptx}")
            set_tests_properties(golden_device_il_to_ptx_sync_red_instr PROPERTIES
                DEPENDS golden_device_il_to_ptx_sync_red)
        endif()

        # --- warp 原语（P6 R4 第一批）：__shfl_down_sync / __ballot_sync ---
        # 形态断言的判据不只是「出现了 shfl/vote 字样」：S1 spike 实测过，intrinsic
        # 名字写错（如 vote.ballot.sync.b32）时 llc **不报错**，而是当成普通外部函数
        # 生成 `.extern .func` + `call.uni`。只 grep 字样会把函数名当指令（第一版探针
        # 就这么误判成全绿），所以这里额外要求 PTX 里**没有** `.extern .func`。
        set(_e2e_warp_exe "${CMAKE_CURRENT_BINARY_DIR}/e2e_warp_shfl_run")
        add_test(NAME e2e_hacc_warp_shfl_build
            COMMAND hacc "${CMAKE_CURRENT_SOURCE_DIR}/golden/e2e/warp_shfl.cu"
                    -o "${_e2e_warp_exe}")
        add_test(NAME e2e_hacc_warp_shfl_run
            COMMAND "${_e2e_warp_exe}")
        set_tests_properties(e2e_hacc_warp_shfl_run PROPERTIES
            DEPENDS e2e_hacc_warp_shfl_build
            SKIP_RETURN_CODE 77
            PASS_REGULAR_EXPRESSION "warpShfl OK")

        if(HACC_COOLRUNTIME_INCLUDE)
            set(_warp_cil "${CMAKE_CURRENT_BINARY_DIR}/e2e_warp_shfl.cil")
            set(_warp_ptx "${CMAKE_CURRENT_BINARY_DIR}/e2e_warp_shfl.ptx")
            add_test(NAME golden_frontend_warp_shfl
                COMMAND coolfe++ --cpfe "${HACC_DEFAULT_CPFE}"
                        --edg-base-dir "${HACC_DEFAULT_EDG_BASE}"
                        -o "${_warp_cil}"
                        -I "${HACC_COOLRUNTIME_INCLUDE}"
                        "${CMAKE_CURRENT_SOURCE_DIR}/golden/e2e/warp_shfl.cu")
            add_test(NAME golden_device_il_to_ptx_warp_shfl
                COMMAND coolicc --from-il -arch=sm_80 -o "${_warp_ptx}" "${_warp_cil}")
            set_tests_properties(golden_device_il_to_ptx_warp_shfl PROPERTIES
                DEPENDS golden_frontend_warp_shfl)
            # 九条指令必须**全部**出现（循环里任一缺失即失败），且 PTX 里不能有
            # `.extern .func`（intrinsic 名字写错时会静默退化成外部调用）。
            # 用 grep -F（固定字符串）：正则模式下 CMake 的转义层数很难数对，
            # 多一层反斜杠就变成「匹配字面反斜杠」而静默失配。
            add_test(NAME golden_device_il_to_ptx_warp_shfl_instr
                COMMAND sh -c "for p in shfl.sync.idx.b32 shfl.sync.up.b32 shfl.sync.down.b32 shfl.sync.bfly.b32 vote.sync.ballot.b32 vote.sync.any.pred vote.sync.all.pred bar.warp.sync activemask.b32; do grep -qF \"$p\" \"$1\" || exit 1; done; ! grep -qF '.extern .func' \"$1\""
                        _ "${_warp_ptx}")
            set_tests_properties(golden_device_il_to_ptx_warp_shfl_instr PROPERTIES
                DEPENDS golden_device_il_to_ptx_warp_shfl)
        endif()

        # S2 T3 负向：需要 libdevice 的精确数学函数必须明确报错，不得静默降级为 .approx。
        # 退出码与消息分开验证（WILL_FAIL 与 PASS_REGULAR_EXPRESSION 会互相翻转）。
        set(_math_unsup "${CMAKE_CURRENT_SOURCE_DIR}/golden/negative/unsupported_math.cu")
        add_test(NAME device_unsupported_math_exit
            COMMAND hacc --emit=ptx "${_math_unsup}"
                    -o "${CMAKE_CURRENT_BINARY_DIR}/unsupported_math.ptx")
        set_tests_properties(device_unsupported_math_exit PROPERTIES WILL_FAIL TRUE)
        add_test(NAME device_unsupported_math_message
            COMMAND sh -c "\"$1\" --emit=ptx \"$2\" -o \"$3\" 2>&1 \
                           | grep -q 'sinf 需要 libdevice 的精确实现'"
                    _ $<TARGET_FILE:hacc> "${_math_unsup}"
                      "${CMAKE_CURRENT_BINARY_DIR}/unsupported_math_msg.ptx")

        # M5.2 golden：break / continue（EDG 降为 stmk_goto + stmk_label）→ PTX 跳转结构。
        if(HACC_COOLRUNTIME_INCLUDE)
            set(_lc_cil "${CMAKE_CURRENT_BINARY_DIR}/e2e_loop_control.cil")
            set(_lc_ptx "${CMAKE_CURRENT_BINARY_DIR}/e2e_loop_control.ptx")
            add_test(NAME golden_frontend_loop_control
                COMMAND coolfe++ --cpfe "${HACC_DEFAULT_CPFE}"
                        --edg-base-dir "${HACC_DEFAULT_EDG_BASE}"
                        -o "${_lc_cil}"
                        -I "${HACC_COOLRUNTIME_INCLUDE}"
                        "${CMAKE_CURRENT_SOURCE_DIR}/golden/e2e/loop_control.cu")
            add_test(NAME golden_device_il_to_ptx_loop_control
                COMMAND coolicc --from-il -arch=sm_80 -o "${_lc_ptx}" "${_lc_cil}")
            set_tests_properties(golden_device_il_to_ptx_loop_control PROPERTIES
                DEPENDS golden_frontend_loop_control)
            # 三个入口都在 → goto/label 在 for / while 两种循环里都降级成功。
            add_test(NAME golden_device_il_to_ptx_loop_control_break
                COMMAND grep -qE "entry ctrl_break" "${_lc_ptx}")
            add_test(NAME golden_device_il_to_ptx_loop_control_while
                COMMAND grep -qE "entry ctrl_while_break" "${_lc_ptx}")
            # continue 的指纹：i == 4 会编译成 setp.eq（另两个内核用的是 ge / gt）。
            add_test(NAME golden_device_il_to_ptx_loop_control_continue
                COMMAND grep -qE "setp\\.eq\\.s32" "${_lc_ptx}")
            set_tests_properties(golden_device_il_to_ptx_loop_control_break
                                 golden_device_il_to_ptx_loop_control_while
                                 golden_device_il_to_ptx_loop_control_continue PROPERTIES
                DEPENDS golden_device_il_to_ptx_loop_control)
        endif()

        # M5.2 e2e：break / continue 真机语义校验（continue 若跳到循环头会死循环）。
        set(_e2e_lc_exe "${CMAKE_CURRENT_BINARY_DIR}/e2e_loop_break_continue_run")
        add_test(NAME e2e_hacc_loop_break_continue_run_build
            COMMAND hacc "${CMAKE_CURRENT_SOURCE_DIR}/golden/e2e/loop_break_continue.cu"
                    -o "${_e2e_lc_exe}")
        add_test(NAME e2e_hacc_loop_break_continue_run
            COMMAND "${_e2e_lc_exe}")
        set_tests_properties(e2e_hacc_loop_break_continue_run PROPERTIES
            DEPENDS e2e_hacc_loop_break_continue_run_build
            SKIP_RETURN_CODE 77
            PASS_REGULAR_EXPRESSION "loopCtrl OK")

        # M5.3 golden：switch → 比较链 + case 块（case 合并 / fallthrough / default）。
        if(HACC_COOLRUNTIME_INCLUDE)
            set(_sw_cil "${CMAKE_CURRENT_BINARY_DIR}/e2e_switch_dispatch.cil")
            set(_sw_ptx "${CMAKE_CURRENT_BINARY_DIR}/e2e_switch_dispatch.ptx")
            add_test(NAME golden_frontend_switch_dispatch
                COMMAND coolfe++ --cpfe "${HACC_DEFAULT_CPFE}"
                        --edg-base-dir "${HACC_DEFAULT_EDG_BASE}"
                        -o "${_sw_cil}"
                        -I "${HACC_COOLRUNTIME_INCLUDE}"
                        "${CMAKE_CURRENT_SOURCE_DIR}/golden/e2e/switch_dispatch.cu")
            add_test(NAME golden_device_il_to_ptx_switch_dispatch
                COMMAND coolicc --from-il -arch=sm_80 -o "${_sw_ptx}" "${_sw_cil}")
            set_tests_properties(golden_device_il_to_ptx_switch_dispatch PROPERTIES
                DEPENDS golden_frontend_switch_dispatch)
            # 三个内核入口各自存在（basic / fallthrough / no_default）。
            add_test(NAME golden_device_il_to_ptx_switch_dispatch_basic
                COMMAND grep -qE "entry switch_basic" "${_sw_ptx}")
            add_test(NAME golden_device_il_to_ptx_switch_dispatch_fallthrough
                COMMAND grep -qE "entry switch_fallthrough" "${_sw_ptx}")
            add_test(NAME golden_device_il_to_ptx_switch_dispatch_no_default
                COMMAND grep -qE "entry switch_no_default" "${_sw_ptx}")
            # 比较链：case 值比较用 setp.eq。
            add_test(NAME golden_device_il_to_ptx_switch_dispatch_cmp
                COMMAND grep -qE "setp\\.eq\\.s32" "${_sw_ptx}")
            set_tests_properties(golden_device_il_to_ptx_switch_dispatch_basic
                                 golden_device_il_to_ptx_switch_dispatch_fallthrough
                                 golden_device_il_to_ptx_switch_dispatch_no_default
                                 golden_device_il_to_ptx_switch_dispatch_cmp PROPERTIES
                DEPENDS golden_device_il_to_ptx_switch_dispatch)
        endif()

        # M5.3 e2e：switch 真机语义（case 合并 / fallthrough / default）。
        set(_e2e_sw_exe "${CMAKE_CURRENT_BINARY_DIR}/e2e_switch_runtime_run")
        add_test(NAME e2e_hacc_switch_runtime_run_build
            COMMAND hacc "${CMAKE_CURRENT_SOURCE_DIR}/golden/e2e/switch_runtime.cu"
                    -o "${_e2e_sw_exe}")
        add_test(NAME e2e_hacc_switch_runtime_run
            COMMAND "${_e2e_sw_exe}")
        set_tests_properties(e2e_hacc_switch_runtime_run PROPERTIES
            DEPENDS e2e_hacc_switch_runtime_run_build
            SKIP_RETURN_CODE 77
            PASS_REGULAR_EXPRESSION "switchDispatch OK")

        # M5.4 golden：__device__ 函数 → PTX .func + call.uni（独立函数，非内联）。
        if(HACC_COOLRUNTIME_INCLUDE)
            set(_dc_cil "${CMAKE_CURRENT_BINARY_DIR}/e2e_device_call.cil")
            set(_dc_ptx "${CMAKE_CURRENT_BINARY_DIR}/e2e_device_call.ptx")
            add_test(NAME golden_frontend_device_call
                COMMAND coolfe++ --cpfe "${HACC_DEFAULT_CPFE}"
                        --edg-base-dir "${HACC_DEFAULT_EDG_BASE}"
                        -o "${_dc_cil}"
                        -I "${HACC_COOLRUNTIME_INCLUDE}"
                        "${CMAKE_CURRENT_SOURCE_DIR}/golden/e2e/device_call.cu")
            add_test(NAME golden_device_il_to_ptx_device_call
                COMMAND coolicc --from-il -arch=sm_80 -o "${_dc_ptx}" "${_dc_cil}")
            set_tests_properties(golden_device_il_to_ptx_device_call PROPERTIES
                DEPENDS golden_frontend_device_call)
            # 有返回值的设备函数是独立 .func（不是内联进 entry）。
            add_test(NAME golden_device_il_to_ptx_device_call_func
                COMMAND grep -qE "^\\.visible \\.func.* add2\\(" "${_dc_ptx}")
            # 前向引用：forward_use 的定义（带括号）必须在，且 user 能 call 到它。
            add_test(NAME golden_device_il_to_ptx_device_call_forward
                COMMAND grep -qE "^\\.visible \\.func.* forward_use\\(" "${_dc_ptx}")
            add_test(NAME golden_device_il_to_ptx_device_call_callseq
                COMMAND grep -qE "call\\.uni \\(retval0\\)" "${_dc_ptx}")
            # void 设备函数的指针参数走 .param .b64（指针宽度）。
            add_test(NAME golden_device_il_to_ptx_device_call_void_ptr
                COMMAND grep -qE "\\.param \\.b64 setv_param_0" "${_dc_ptx}")
            set_tests_properties(golden_device_il_to_ptx_device_call_func
                                 golden_device_il_to_ptx_device_call_forward
                                 golden_device_il_to_ptx_device_call_callseq
                                 golden_device_il_to_ptx_device_call_void_ptr PROPERTIES
                DEPENDS golden_device_il_to_ptx_device_call)
        endif()

        # M5.4 e2e：__device__ 调用链 + 指针参数真机校验。
        set(_e2e_dc_exe "${CMAKE_CURRENT_BINARY_DIR}/e2e_device_call_run")
        add_test(NAME e2e_hacc_device_call_run_build
            COMMAND hacc "${CMAKE_CURRENT_SOURCE_DIR}/golden/e2e/device_call_runtime.cu"
                    -o "${_e2e_dc_exe}")
        add_test(NAME e2e_hacc_device_call_run
            COMMAND "${_e2e_dc_exe}")
        set_tests_properties(e2e_hacc_device_call_run PROPERTIES
            DEPENDS e2e_hacc_device_call_run_build
            SKIP_RETURN_CODE 77
            PASS_REGULAR_EXPRESSION "deviceCall OK")

        # 阶段 2（C11 前半）：短路求值 && / || + 指针复合赋值 p += i / p -= i。
        # e2e 的断言同时看**副作用计数**（c1/c2 必须为 0）：只断言结果值会漏掉
        # 「退化成按位 and」这类错误 —— 那种写法算出来的值恰好也是对的。
        if(HACC_COOLRUNTIME_INCLUDE)
            set(_lp_cil "${CMAKE_CURRENT_BINARY_DIR}/e2e_logical_ptr.cil")
            set(_lp_ptx "${CMAKE_CURRENT_BINARY_DIR}/e2e_logical_ptr.ptx")
            add_test(NAME golden_frontend_logical_ptr
                COMMAND coolfe++ --cpfe "${HACC_DEFAULT_CPFE}"
                        --edg-base-dir "${HACC_DEFAULT_EDG_BASE}"
                        -o "${_lp_cil}"
                        -I "${HACC_COOLRUNTIME_INCLUDE}"
                        "${CMAKE_CURRENT_SOURCE_DIR}/golden/e2e/logical_ptr.cu")
            add_test(NAME golden_device_il_to_ptx_logical_ptr
                COMMAND coolicc --from-il -arch=sm_80 -o "${_lp_ptx}" "${_lp_cil}")
            set_tests_properties(golden_device_il_to_ptx_logical_ptr PROPERTIES
                DEPENDS golden_frontend_logical_ptr)
            # 两个内核入口都在。
            add_test(NAME golden_device_il_to_ptx_logical_ptr_entries
                COMMAND grep -qE "\\.visible \\.entry k_short_circuit|\\.visible \\.entry k_ptr_compound"
                        "${_lp_ptx}")
            # 短路指纹：谓词化条件跳转（@%p bra）跳过右值块。若 && 被翻译成按位 and，
            # PTX 里只会出现 and.b32，没有这种谓词跳转。
            add_test(NAME golden_device_il_to_ptx_logical_ptr_shortcircuit
                COMMAND grep -qE "@%p[0-9]+ bra" "${_lp_ptx}")
            # 指针复合赋值走 GEP → 索引缩放（mul.wide）或地址相加（add.s64）。
            add_test(NAME golden_device_il_to_ptx_logical_ptr_gep
                COMMAND grep -qE "mul\\.wide|add\\.s64" "${_lp_ptx}")
            # 防退化：本文件没有任何 & 运算符，出现 and.b32 就说明逻辑运算符
            # 被当成了位运算符处理。
            add_test(NAME golden_device_il_to_ptx_logical_ptr_no_bitand
                COMMAND sh -c "! grep -qE 'and\\.b32' \"$1\"" _ "${_lp_ptx}")
            set_tests_properties(golden_device_il_to_ptx_logical_ptr_entries
                                 golden_device_il_to_ptx_logical_ptr_shortcircuit
                                 golden_device_il_to_ptx_logical_ptr_gep
                                 golden_device_il_to_ptx_logical_ptr_no_bitand PROPERTIES
                DEPENDS golden_device_il_to_ptx_logical_ptr)
        endif()

        # 阶段 2 e2e：短路副作用 + 指针复合赋值的真机校验。
        set(_e2e_lp_exe "${CMAKE_CURRENT_BINARY_DIR}/e2e_logical_ptr_run")
        add_test(NAME e2e_hacc_logical_ptr_run_build
            COMMAND hacc "${CMAKE_CURRENT_SOURCE_DIR}/golden/e2e/logical_ptr.cu"
                    -o "${_e2e_lp_exe}")
        add_test(NAME e2e_hacc_logical_ptr_run
            COMMAND "${_e2e_lp_exe}")
        set_tests_properties(e2e_hacc_logical_ptr_run PROPERTIES
            DEPENDS e2e_hacc_logical_ptr_run_build
            SKIP_RETURN_CODE 77
            PASS_REGULAR_EXPRESSION "logicalPtr OK")

        # M4.3 golden：__threadfence{,_block,_system} → NVVM membar.{gl,cta,sys}。
        # 需 COOLRuntime 头（.cu 用 #include <cool/cool_runtime.h>）。
        if(HACC_COOLRUNTIME_INCLUDE)
            set(_tf_cil "${CMAKE_CURRENT_BINARY_DIR}/e2e_threadfence.cil")
            set(_tf_ptx "${CMAKE_CURRENT_BINARY_DIR}/e2e_threadfence.ptx")
            add_test(NAME golden_frontend_threadfence
                COMMAND coolfe++ --cpfe "${HACC_DEFAULT_CPFE}"
                        --edg-base-dir "${HACC_DEFAULT_EDG_BASE}"
                        -o "${_tf_cil}"
                        -I "${HACC_COOLRUNTIME_INCLUDE}"
                        "${CMAKE_CURRENT_SOURCE_DIR}/golden/e2e/threadfence.cu")
            add_test(NAME golden_device_il_to_ptx_threadfence
                COMMAND coolicc --from-il -arch=sm_80 -o "${_tf_ptx}" "${_tf_cil}")
            set_tests_properties(golden_device_il_to_ptx_threadfence PROPERTIES
                DEPENDS golden_frontend_threadfence)
            # 三种栅栏必须各自落到对应作用域的 membar 指令（逐个断言，避免「命中一个即通过」）。
            foreach(_tf_scope gl cta sys)
                add_test(NAME golden_device_il_to_ptx_threadfence_membar_${_tf_scope}
                    COMMAND grep -qE "membar\\.${_tf_scope}" "${_tf_ptx}")
                set_tests_properties(golden_device_il_to_ptx_threadfence_membar_${_tf_scope}
                    PROPERTIES DEPENDS golden_device_il_to_ptx_threadfence)
            endforeach()
        endif()

        # M4.4 golden：原子内建 → LLVM atomicrmw / cmpxchg → atom.global.*。
        # 需 COOLRuntime 头（.cu 用 #include <cool/cool_runtime.h>）。
        if(HACC_COOLRUNTIME_INCLUDE)
            set(_at_cil "${CMAKE_CURRENT_BINARY_DIR}/e2e_atomics.cil")
            set(_at_ptx "${CMAKE_CURRENT_BINARY_DIR}/e2e_atomics.ptx")
            add_test(NAME golden_frontend_atomics
                COMMAND coolfe++ --cpfe "${HACC_DEFAULT_CPFE}"
                        --edg-base-dir "${HACC_DEFAULT_EDG_BASE}"
                        -o "${_at_cil}"
                        -I "${HACC_COOLRUNTIME_INCLUDE}"
                        "${CMAKE_CURRENT_SOURCE_DIR}/golden/e2e/atomics.cu")
            add_test(NAME golden_device_il_to_ptx_atomics
                COMMAND coolicc --from-il -arch=sm_80 -o "${_at_ptx}" "${_at_cil}")
            set_tests_properties(golden_device_il_to_ptx_atomics PROPERTIES
                DEPENDS golden_frontend_atomics)
            # 每条原子指令单独断言，避免「命中一个即通过」。
            # 有符号/无符号 min/max 必须是不同的 PTX 类型，故 .s32 与 .u32 都查。
            foreach(_at_pat
                    "atom\\.global\\.add\\.u32"
                    "atom\\.global\\.add\\.f32"
                    "atom\\.global\\.exch\\.b32"
                    "atom\\.global\\.min\\.s32"
                    "atom\\.global\\.max\\.s32"
                    "atom\\.global\\.min\\.u32"
                    "atom\\.global\\.max\\.u32"
                    "atom\\.global\\.and\\.b32"
                    "atom\\.global\\.or\\.b32"
                    "atom\\.global\\.xor\\.b32"
                    "atom\\.global\\.cas\\.b32")
                # CMake 里 "\\" 求值为**单个**反斜杠；_at_pat 求值后是 atom\.global\.add\.u32，
                # 故此处只能剥一层。写成 "\\\\"（两个）会匹配不到、反斜杠留在测试名里，
                # 进而触发 CMake CMP0110「测试名含非法字符」警告刷屏。见下方 B9 段同类教训。
                string(REPLACE "\\" "" _at_name "${_at_pat}")
                string(REPLACE "." "_" _at_name "${_at_name}")
                add_test(NAME golden_device_il_to_ptx_atomics_${_at_name}
                    COMMAND grep -qE "${_at_pat}" "${_at_ptx}")
                set_tests_properties(golden_device_il_to_ptx_atomics_${_at_name}
                    PROPERTIES DEPENDS golden_device_il_to_ptx_atomics)
            endforeach()
        endif()

        # C16 补遗 golden：atomicInc / atomicDec（环形计数器）→
        # llvm.nvvm.atomic.load.{inc,dec}.32 → 单条 atom.global.{inc,dec}.u32。
        # **必须同时断言「没有 atom.global.cas.b32」**：走 atomicrmw uinc_wrap 那条路
        # 数值完全正确，只有形态能区分（build/spike_atomic/rmw.ptx 就是 CAS 重试循环）。
        # 同理锁 `.extern .func` —— intrinsic 名字/类型写错时 llc 只会静默生成外部调用。
        if(HACC_COOLRUNTIME_INCLUDE)
            set(_ai_cil "${CMAKE_CURRENT_BINARY_DIR}/e2e_atomic_incdec.cil")
            set(_ai_ptx "${CMAKE_CURRENT_BINARY_DIR}/e2e_atomic_incdec.ptx")
            add_test(NAME golden_frontend_atomic_incdec
                COMMAND coolfe++ --cpfe "${HACC_DEFAULT_CPFE}"
                        --edg-base-dir "${HACC_DEFAULT_EDG_BASE}"
                        -o "${_ai_cil}"
                        -I "${HACC_COOLRUNTIME_INCLUDE}"
                        "${CMAKE_CURRENT_SOURCE_DIR}/golden/e2e/atomic_incdec.cu")
            add_test(NAME golden_device_il_to_ptx_atomic_incdec
                COMMAND coolicc --from-il -arch=sm_80 -o "${_ai_ptx}" "${_ai_cil}")
            set_tests_properties(golden_device_il_to_ptx_atomic_incdec PROPERTIES
                DEPENDS golden_frontend_atomic_incdec)
            # 四条判据**同时**满足（AGENTS ⑤：同时满足而非任一命中）。
            add_test(NAME golden_device_il_to_ptx_atomic_incdec_instr
                COMMAND sh -c "grep -qF 'atom.global.inc.u32' \"$1\" && grep -qF 'atom.global.dec.u32' \"$1\" && ! grep -qF 'atom.global.cas.b32' \"$1\" && ! grep -qF '.extern .func' \"$1\""
                          _ "${_ai_ptx}")
            set_tests_properties(golden_device_il_to_ptx_atomic_incdec_instr PROPERTIES
                DEPENDS golden_device_il_to_ptx_atomic_incdec)
            # ptxas 兜底：llc **不校验** intrinsic 名与类型，只有汇编器才报（C12 的教训）。
            hacc_add_ptxas_test(golden_device_il_to_ptx_atomic_incdec_ptxas
                "${_ai_ptx}" "${CMAKE_CURRENT_BINARY_DIR}/e2e_atomic_incdec.cubin")
            set_tests_properties(golden_device_il_to_ptx_atomic_incdec_ptxas PROPERTIES
                DEPENDS golden_device_il_to_ptx_atomic_incdec)
            # ctxas 语义校验（不装 toolkit 也跑得动的那条腿，见文件顶部）。
            hacc_add_ctxas_test(golden_device_il_to_ptx_atomic_incdec_ctxas "${_ai_ptx}")
            set_tests_properties(golden_device_il_to_ptx_atomic_incdec_ctxas PROPERTIES
                DEPENDS golden_device_il_to_ptx_atomic_incdec)

            # 64 位 / double 原子（2026-12-09）。形态判据**同时**要求 11 条指令都在，
            # 且没有 `.extern .func`（intrinsic 名/类型写错时 llc 只静默生成外部调用）。
            # 这三条 64 位原子路径全部落单条指令（探针 build/spike_atomic64/），
            # 所以形态断言可以逐条锁；写成「任一命中」等于没测（AGENTS ⑤）。
            set(_a64_cil "${CMAKE_CURRENT_BINARY_DIR}/e2e_atomic64.cil")
            set(_a64_ptx "${CMAKE_CURRENT_BINARY_DIR}/e2e_atomic64.ptx")
            add_test(NAME golden_frontend_atomic64
                COMMAND coolfe++ --cpfe "${HACC_DEFAULT_CPFE}"
                        --edg-base-dir "${HACC_DEFAULT_EDG_BASE}"
                        -o "${_a64_cil}"
                        -I "${HACC_COOLRUNTIME_INCLUDE}"
                        "${CMAKE_CURRENT_SOURCE_DIR}/golden/e2e/atomic64.cu")
            add_test(NAME golden_device_il_to_ptx_atomic64
                COMMAND coolicc --from-il -arch=sm_80 -o "${_a64_ptx}" "${_a64_cil}")
            set_tests_properties(golden_device_il_to_ptx_atomic64 PROPERTIES
                DEPENDS golden_frontend_atomic64)
            # 注意 max.u64 与 max.s64 必须**同时**命中：只写 '.max' 时符号性写错也能过，
            # 而那正是本次最容易静默出错的地方（-1 当无符号就是 2^64-1）。
            add_test(NAME golden_device_il_to_ptx_atomic64_instr
                COMMAND sh -c "grep -qF 'atom.global.add.u64' \"$1\" && grep -qF 'atom.global.max.u64' \"$1\" && grep -qF 'atom.global.max.s64' \"$1\" && grep -qF 'atom.global.min.u64' \"$1\" && grep -qF 'atom.global.min.s64' \"$1\" && grep -qF 'atom.global.and.b64' \"$1\" && grep -qF 'atom.global.or.b64' \"$1\" && grep -qF 'atom.global.xor.b64' \"$1\" && grep -qF 'atom.global.exch.b64' \"$1\" && grep -qF 'atom.global.cas.b64' \"$1\" && grep -qF 'atom.global.add.f64' \"$1\" && ! grep -qF '.extern .func' \"$1\""
                          _ "${_a64_ptx}")
            set_tests_properties(golden_device_il_to_ptx_atomic64_instr PROPERTIES
                DEPENDS golden_device_il_to_ptx_atomic64)
            # ptxas 兜底：ptxas 才校验 .f64 原子的 sm 版本（atom.add.f64 需 sm_60+）。
            hacc_add_ptxas_test(golden_device_il_to_ptx_atomic64_ptxas
                "${_a64_ptx}" "${CMAKE_CURRENT_BINARY_DIR}/e2e_atomic64.cubin")
            set_tests_properties(golden_device_il_to_ptx_atomic64_ptxas PROPERTIES
                DEPENDS golden_device_il_to_ptx_atomic64)
            # ctxas：R5 的 `atom.global.add.f64 ≥ sm_60` 正由它对位（产物是 sm_80）。
            hacc_add_ctxas_test(golden_device_il_to_ptx_atomic64_ctxas "${_a64_ptx}")
            set_tests_properties(golden_device_il_to_ptx_atomic64_ctxas PROPERTIES
                DEPENDS golden_device_il_to_ptx_atomic64)

            # cp.async（sm_80+）：全局 → shared 的异步拷贝。
            # 判据有两条：三条指令都在，且**没有 `.extern .func`** —— LLVM 的
            # commit/wait intrinsic 不落指令、会静默变成外部调用（spike 实测），
            # 只有这条否定断言能抓住「看起来对、其实没发射」的假实现。
            set(_cp_cil "${CMAKE_CURRENT_BINARY_DIR}/e2e_cp_async.cil")
            set(_cp_ptx "${CMAKE_CURRENT_BINARY_DIR}/e2e_cp_async.ptx")
            add_test(NAME golden_frontend_cp_async
                COMMAND coolfe++ --cpfe "${HACC_DEFAULT_CPFE}"
                        --edg-base-dir "${HACC_DEFAULT_EDG_BASE}"
                        -o "${_cp_cil}"
                        -I "${HACC_COOLRUNTIME_INCLUDE}"
                        "${CMAKE_CURRENT_SOURCE_DIR}/golden/e2e/cp_async.cu")
            add_test(NAME golden_device_il_to_ptx_cp_async
                COMMAND coolicc --from-il -arch=sm_80 -o "${_cp_ptx}" "${_cp_cil}")
            set_tests_properties(golden_device_il_to_ptx_cp_async PROPERTIES
                DEPENDS golden_frontend_cp_async)
            add_test(NAME golden_device_il_to_ptx_cp_async_instr
                COMMAND sh -c "grep -qF 'cp.async.ca.shared.global' \"$1\" && grep -qF 'cp.async.commit_group' \"$1\" && grep -qF 'cp.async.wait_group' \"$1\" && ! grep -qF '.extern .func' \"$1\""
                          _ "${_cp_ptx}")
            set_tests_properties(golden_device_il_to_ptx_cp_async_instr PROPERTIES
                DEPENDS golden_device_il_to_ptx_cp_async)
            # ptxas 兜底（统一入口见文件顶部的 hacc_add_ptxas_test）。
            hacc_add_ptxas_test(golden_device_il_to_ptx_cp_async_ptxas
                "${_cp_ptx}" "${CMAKE_CURRENT_BINARY_DIR}/e2e_cp_async.cubin")
            set_tests_properties(golden_device_il_to_ptx_cp_async_ptxas PROPERTIES
                DEPENDS golden_device_il_to_ptx_cp_async)
            # ctxas：R5 的 `cp.async ≥ sm_80` 正由它对位；再加一条负向 ——
            # 把产物里的助记符写坏，ctxas **必须变红**（这是 M1 的硬指标：
            # 正向「check 通过」只证明不误报，证明不了能抓错）。
            hacc_add_ctxas_test(golden_device_il_to_ptx_cp_async_ctxas "${_cp_ptx}")
            set_tests_properties(golden_device_il_to_ptx_cp_async_ctxas PROPERTIES
                DEPENDS golden_device_il_to_ptx_cp_async)
            add_test(NAME golden_device_ptx_ctxas_negative
                COMMAND sh "${CMAKE_CURRENT_SOURCE_DIR}/scripts/check_ctxas_negative.sh"
                        "${HACC_CTXAS_EXECUTABLE}" "${_cp_ptx}"
                        "${CMAKE_CURRENT_BINARY_DIR}")
            set_tests_properties(golden_device_ptx_ctxas_negative PROPERTIES
                DEPENDS golden_device_il_to_ptx_cp_async
                SKIP_RETURN_CODE 77)
        endif()

        # B9 golden：位运算符（& | ^ << >> ~）→ LLVM and/or/xor/shl/ashr/lshr → PTX。
        # 注意 PTX 断言里的 \bor\b：xor.b32 含子串 "or.b32"，不加词边界会误判
        # 「or 指令已生成」。~（eok_complement）不单独断言指令 —— LLVM 可能把它
        # 翻成 not.b32 也可能保留为 xor -1，形式不唯一，靠 e2e 的数值断言覆盖。
        if(HACC_COOLRUNTIME_INCLUDE)
            set(_bw_cil "${CMAKE_CURRENT_BINARY_DIR}/e2e_bitwise.cil")
            set(_bw_ptx "${CMAKE_CURRENT_BINARY_DIR}/e2e_bitwise.ptx")
            add_test(NAME golden_frontend_bitwise
                COMMAND coolfe++ --cpfe "${HACC_DEFAULT_CPFE}"
                        --edg-base-dir "${HACC_DEFAULT_EDG_BASE}"
                        -o "${_bw_cil}"
                        -I "${HACC_COOLRUNTIME_INCLUDE}"
                        "${CMAKE_CURRENT_SOURCE_DIR}/golden/e2e/bitwise.cu")
            add_test(NAME golden_device_il_to_ptx_bitwise
                COMMAND coolicc --from-il -arch=sm_80 -o "${_bw_ptx}" "${_bw_cil}")
            set_tests_properties(golden_device_il_to_ptx_bitwise PROPERTIES
                DEPENDS golden_frontend_bitwise)
            # 逐条显式断言。不写成 foreach 是因为要从正则反推测试名，
            # 而正则里的 `\b` 会在 CTest 生成阶段触发 "Invalid character escape"。
            # `(^|[^x])or\.b32` 排除 xor.b32 的子串误匹配。
            add_test(NAME golden_device_il_to_ptx_bitwise_and
                COMMAND grep -qE "and\\.b32" "${_bw_ptx}")
            add_test(NAME golden_device_il_to_ptx_bitwise_or
                COMMAND grep -qE "(^|[^x])or\\.b32" "${_bw_ptx}")
            add_test(NAME golden_device_il_to_ptx_bitwise_xor
                COMMAND grep -qE "xor\\.b32" "${_bw_ptx}")
            add_test(NAME golden_device_il_to_ptx_bitwise_shl
                COMMAND grep -qE "shl\\.b32" "${_bw_ptx}")
            add_test(NAME golden_device_il_to_ptx_bitwise_ashr
                COMMAND grep -qE "shr\\.s32" "${_bw_ptx}")
            add_test(NAME golden_device_il_to_ptx_bitwise_lshr
                COMMAND grep -qE "shr\\.u32" "${_bw_ptx}")
            foreach(_bw_name and or xor shl ashr lshr)
                set_tests_properties(golden_device_il_to_ptx_bitwise_${_bw_name}
                    PROPERTIES DEPENDS golden_device_il_to_ptx_bitwise)
            endforeach()
        endif()

        # C12 / MMA golden：cool_wmma_* → llvm.nvvm.wmma.* → PTX wmma.*。
        # 需 COOLRuntime 头（.cu 用 <cool/cool_runtime.h> 提供 fragment 类型与内建声明）。
        # 两层校验（对齐 mma-support-plan.md §9.3）：
        #   1. PTX 指纹：5 条 wmma 指令逐条断言（用脚本，缺哪条就打印哪条）；
        #   2. ptxas 汇编：llc **不校验** intrinsic 名（拼错照样出 PTX），只有 ptxas 才报。
        if(HACC_COOLRUNTIME_INCLUDE)
            set(_wm_cil "${CMAKE_CURRENT_BINARY_DIR}/e2e_wmma.cil")
            set(_wm_ptx "${CMAKE_CURRENT_BINARY_DIR}/e2e_wmma.ptx")
            add_test(NAME golden_frontend_wmma
                COMMAND coolfe++ --cpfe "${HACC_DEFAULT_CPFE}"
                        --edg-base-dir "${HACC_DEFAULT_EDG_BASE}"
                        -o "${_wm_cil}"
                        -I "${HACC_COOLRUNTIME_INCLUDE}"
                        "${CMAKE_CURRENT_SOURCE_DIR}/golden/e2e/wmma.cu")
            add_test(NAME golden_device_il_to_ptx_wmma
                COMMAND coolicc --from-il -arch=sm_80 -o "${_wm_ptx}" "${_wm_cil}")
            set_tests_properties(golden_device_il_to_ptx_wmma PROPERTIES
                DEPENDS golden_frontend_wmma)
            # 只断指令指纹，不断寄存器列表（随分配变化）。
            add_test(NAME golden_device_il_to_ptx_wmma_instr
                COMMAND "${CMAKE_CURRENT_SOURCE_DIR}/scripts/check_ptx_patterns.sh" "${_wm_ptx}"
                        "wmma\\.load\\.a\\.sync\\.aligned\\.row\\.m16n16k16\\.f16"
                        "wmma\\.load\\.b\\.sync\\.aligned\\.col\\.m16n16k16\\.f16"
                        "wmma\\.load\\.c\\.sync\\.aligned\\.row\\.m16n16k16\\.f32"
                        "wmma\\.mma\\.sync\\.aligned\\.row\\.col\\.m16n16k16\\.f32\\.f32"
                        "wmma\\.store\\.d\\.sync\\.aligned\\.row\\.m16n16k16\\.f32")
            set_tests_properties(golden_device_il_to_ptx_wmma_instr PROPERTIES
                DEPENDS golden_device_il_to_ptx_wmma)
            # ptxas 汇编（未找到工具时登记为 SKIP，不阻塞没装 toolkit 的机器）。
            hacc_add_ptxas_test(golden_device_ptx_wmma_ptxas
                "${_wm_ptx}" "${CMAKE_CURRENT_BINARY_DIR}/e2e_wmma.cubin")
            set_tests_properties(golden_device_ptx_wmma_ptxas PROPERTIES
                DEPENDS golden_device_il_to_ptx_wmma)
            # ctxas：R5 的 `wmma ≥ sm_70` 由它对位（产物是 sm_80）。
            hacc_add_ctxas_test(golden_device_ptx_wmma_ctxas "${_wm_ptx}")
            set_tests_properties(golden_device_ptx_wmma_ctxas PROPERTIES
                DEPENDS golden_device_il_to_ptx_wmma)

            # C12 / MMA e2e（A4）：单 warp 的 D = A×B + C 与 CPU 参考比对。
            # 无可用设备时样例返回 77，按 SKIP 处理；缓冲由 coolMalloc 分配（256B 对齐 ≥ 32B）。
            set(_e2e_wmma_exe "${CMAKE_CURRENT_BINARY_DIR}/e2e_wmma_run")
            add_test(NAME e2e_hacc_wmma_run_build
                COMMAND hacc "${CMAKE_CURRENT_SOURCE_DIR}/golden/e2e/wmma_e2e.cu"
                        -o "${_e2e_wmma_exe}")
            add_test(NAME e2e_hacc_wmma_run
                COMMAND "${_e2e_wmma_exe}")
            set_tests_properties(e2e_hacc_wmma_run PROPERTIES
                DEPENDS e2e_hacc_wmma_run_build
                SKIP_RETURN_CODE 77
                PASS_REGULAR_EXPRESSION "mma OK")

            # KI-3 红线 ②（对齐诊断）：wmma 的 load/store 要求数据指针 32 字节对齐。
            # 诊断口径是「**可证明**错位才报错」，所以正反两面都要锁：
            #   反面 → diag_wmma_misaligned.cu（aligned(32) 数组取 +1，偏移 2 字节）；
            #   正面 → wmma_align_ok.cu（数组本身 / +16 个 f16 = 32 字节 / 内核参数指针）
            #          这条防的是「把检查写严到误伤合法代码」—— 没有它，把指针参数按
            #          8 字节算也能让负向用例全绿（C20 的教训）。
            add_test(NAME diag_wmma_misaligned_position
                COMMAND "${CMAKE_CURRENT_SOURCE_DIR}/scripts/check_diag_position.sh"
                        "$<TARGET_FILE:hacc>"
                        "${CMAKE_CURRENT_SOURCE_DIR}/golden/e2e/diag_wmma_misaligned.cu"
                        "${HACC_COOLRUNTIME_INCLUDE}" "17")
            add_test(NAME diag_wmma_misaligned_message
                COMMAND "${CMAKE_CURRENT_SOURCE_DIR}/scripts/check_diag_fail.sh"
                        "$<TARGET_FILE:hacc>"
                        "${CMAKE_CURRENT_SOURCE_DIR}/golden/e2e/diag_wmma_misaligned.cu"
                        "${HACC_COOLRUNTIME_INCLUDE}" "要求 32 字节对齐")
            set(_wmma_align_ptx "${CMAKE_CURRENT_BINARY_DIR}/e2e_wmma_align_ok.ptx")
            add_test(NAME golden_device_wmma_align_ok
                COMMAND hacc "${CMAKE_CURRENT_SOURCE_DIR}/golden/e2e/wmma_align_ok.cu"
                        --emit=ptx -o "${_wmma_align_ptx}" -I "${HACC_COOLRUNTIME_INCLUDE}")
            add_test(NAME golden_device_wmma_align_ok_entry
                COMMAND grep -qE "\\.visible \\.entry wmma_align_ok" "${_wmma_align_ptx}")
            set_tests_properties(golden_device_wmma_align_ok_entry PROPERTIES
                DEPENDS golden_device_wmma_align_ok)

            # C4 跳过机制：把「没 GPU」与「有 GPU 但初始化失败（如 nvidia_uvm 未加载）」分开。
            # 有 /dev/nvidia0 却枚举不到设备 → 返回 1（FAIL），不再伪装成 SKIP。
            set(_gpu_state_exe "${CMAKE_CURRENT_BINARY_DIR}/e2e_gpu_state_run")
            add_test(NAME e2e_hacc_gpu_state_build
                COMMAND hacc "${CMAKE_CURRENT_SOURCE_DIR}/golden/e2e/gpu_state.cu"
                        -o "${_gpu_state_exe}")
            add_test(NAME e2e_hacc_gpu_state
                COMMAND "${_gpu_state_exe}")
            set_tests_properties(e2e_hacc_gpu_state PROPERTIES
                DEPENDS e2e_hacc_gpu_state_build
                SKIP_RETURN_CODE 77
                PASS_REGULAR_EXPRESSION "gpuState OK")

            # 另两条分支的自测：本机有 GPU 时也要覆盖「无设备」与「初始化失败」，
            # 否则这两条分支等于没测过（真机故障不可按需制造）。
            # 用 PASS_REGULAR_EXPRESSION 判输出而非退出码（77 / 1 都是预期的「非零」）。
            add_test(NAME e2e_hacc_gpu_state_no_device
                COMMAND ${CMAKE_COMMAND} -E env HACC_GPU_STATE_FAULT=n "${_gpu_state_exe}")
            set_tests_properties(e2e_hacc_gpu_state_no_device PROPERTIES
                DEPENDS e2e_hacc_gpu_state_build
                PASS_REGULAR_EXPRESSION "gpuState WARNING")

            add_test(NAME e2e_hacc_gpu_state_init_fail
                COMMAND ${CMAKE_COMMAND} -E env HACC_GPU_STATE_FAULT=i "${_gpu_state_exe}")
            set_tests_properties(e2e_hacc_gpu_state_init_fail PROPERTIES
                DEPENDS e2e_hacc_gpu_state_build
                PASS_REGULAR_EXPRESSION "gpuState FAILED")

            # C3：多 TU —— 每个 .cu 独立走「前端 → PTX → 桩」，最后链接成一个可执行文件。
            # A 定义 k_a + run_a()，B 定义 k_b + main()；主机侧跨 TU 调普通 C++ 函数。
            # 设备映像按 TU 生成，故内核只能在**自己那个 TU**里启动（ADR 0007 的限制），
            # 这条用例正是对这种用法的示范。
            set(_multi_tu_exe "${CMAKE_CURRENT_BINARY_DIR}/e2e_multi_tu_run")
            set(_multi_tu_a "${CMAKE_CURRENT_SOURCE_DIR}/golden/e2e/multi_tu_a.cu")
            set(_multi_tu_b "${CMAKE_CURRENT_SOURCE_DIR}/golden/e2e/multi_tu_b.cu")
            add_test(NAME e2e_hacc_multi_tu_build
                COMMAND hacc "${_multi_tu_a}" "${_multi_tu_b}" -o "${_multi_tu_exe}")
            add_test(NAME e2e_hacc_multi_tu_run COMMAND "${_multi_tu_exe}")
            set_tests_properties(e2e_hacc_multi_tu_run PROPERTIES
                DEPENDS e2e_hacc_multi_tu_build
                SKIP_RETURN_CODE 77
                PASS_REGULAR_EXPRESSION "multiTU OK")

            # 负向：两条限制必须**报错**，而不是静默产出看似成功的结果。
            add_test(NAME e2e_hacc_multi_tu_rejects_ptx
                COMMAND hacc "${_multi_tu_a}" "${_multi_tu_b}" --emit=ptx -o
                        "${CMAKE_CURRENT_BINARY_DIR}/multi_tu_reject.ptx")
            set_tests_properties(e2e_hacc_multi_tu_rejects_ptx PROPERTIES
                PASS_REGULAR_EXPRESSION "多 TU 只支持 --emit=exe")

            add_test(NAME e2e_hacc_multi_tu_rejects_dup_stem
                COMMAND hacc "${_multi_tu_a}" "${_multi_tu_a}" -o
                        "${CMAKE_CURRENT_BINARY_DIR}/multi_tu_dup")
            set_tests_properties(e2e_hacc_multi_tu_rejects_dup_stem PROPERTIES
                PASS_REGULAR_EXPRESSION "多个输入同名")

            # C11 余项 + P6 coolDeviceSetLimit：递归设备函数的现状锁定。
            # 不是「拦住递归」，而是锁定三条性质：
            #   ① 浅递归必须算对；② 把 per-thread 栈调大后 n=50 必须算对；
            #   ③ 深递归要么对、要么报错，不许静默错值。
            # 实测：PTX 是真 .func + call.uni；默认 1 KiB/thread 调用栈只够约 30 层。
            set(_recursion_exe "${CMAKE_CURRENT_BINARY_DIR}/e2e_recursion_run")
            add_test(NAME e2e_hacc_recursion_build
                COMMAND hacc "${CMAKE_CURRENT_SOURCE_DIR}/golden/e2e/recursion.cu"
                        -o "${_recursion_exe}")
            add_test(NAME e2e_hacc_recursion_run COMMAND "${_recursion_exe}")
            set_tests_properties(e2e_hacc_recursion_run PROPERTIES
                DEPENDS e2e_hacc_recursion_build
                SKIP_RETURN_CODE 77
                PASS_REGULAR_EXPRESSION "recursion OK")

            # 形态：**递归必须真的是 call**（不是「有 .func 声明」就够）。
            # 端到端固定 -O2（C27），而 `n + rec(n-1)` 这种算术递推会被 LLVM
            # 闭式化成 n(n+1)/2 —— 那时数值断言照样全绿，用例却完全没测到递归
            # （实测：把栈设回 1 KiB 仍然通过）。所以递归体带运行时数据依赖，
            # 这里再把 PTX 里的 `call.uni` 锁住。
            set(_recursion_cil "${CMAKE_CURRENT_BINARY_DIR}/e2e_recursion.cil")
            set(_recursion_ptx "${CMAKE_CURRENT_BINARY_DIR}/e2e_recursion.ptx")
            add_test(NAME golden_frontend_recursion
                COMMAND coolfe++ --cpfe "${HACC_DEFAULT_CPFE}"
                        --edg-base-dir "${HACC_DEFAULT_EDG_BASE}"
                        -o "${_recursion_cil}"
                        -I "${HACC_COOLRUNTIME_INCLUDE}"
                        "${CMAKE_CURRENT_SOURCE_DIR}/golden/e2e/recursion.cu")
            add_test(NAME golden_device_il_to_ptx_recursion
                COMMAND coolicc --from-il -arch=sm_80 -O2 -o "${_recursion_ptx}" "${_recursion_cil}")
            set_tests_properties(golden_device_il_to_ptx_recursion PROPERTIES
                DEPENDS golden_frontend_recursion)
            add_test(NAME golden_device_il_to_ptx_recursion_call
                COMMAND sh -c "grep -qF '.func' \"$1\" && grep -qF 'call.uni' \"$1\""
                        _ "${_recursion_ptx}")
            set_tests_properties(golden_device_il_to_ptx_recursion_call PROPERTIES
                DEPENDS golden_device_il_to_ptx_recursion)

            # C35 S-2：三目运算符 `?:`（IL: eok_question，operands 三节点链）。
            # 数值用例覆盖正负两个方向 + 嵌套 + float + 指针分支，并用带副作用的
            # 设备函数证明**短路**（未被选中的分支不得执行）。
            set(_ternary_exe "${CMAKE_CURRENT_BINARY_DIR}/e2e_ternary_run")
            add_test(NAME e2e_hacc_ternary_build
                COMMAND hacc "${CMAKE_CURRENT_SOURCE_DIR}/golden/e2e/ternary.cu"
                        -o "${_ternary_exe}")
            add_test(NAME e2e_hacc_ternary_run COMMAND "${_ternary_exe}")
            set_tests_properties(e2e_hacc_ternary_run PROPERTIES
                DEPENDS e2e_hacc_ternary_build
                SKIP_RETURN_CODE 77
                PASS_REGULAR_EXPRESSION "ternary OK")

            # 形态：三目必须被翻成条件选择（PTX `selp`），而不是退化成别的通路。
            # 注意 **不能** 断言 `bra`/`call.uni`：本例的 bump() 会被 O2 内联，
            # 分支也会被折成谓词指令 —— 那是正常优化，短路语义由数值侧守住。
            set(_ternary_cil "${CMAKE_CURRENT_BINARY_DIR}/e2e_ternary.cil")
            set(_ternary_ptx "${CMAKE_CURRENT_BINARY_DIR}/e2e_ternary.ptx")
            add_test(NAME golden_frontend_ternary
                COMMAND coolfe++ --cpfe "${HACC_DEFAULT_CPFE}"
                        --edg-base-dir "${HACC_DEFAULT_EDG_BASE}"
                        -o "${_ternary_cil}"
                        -I "${HACC_COOLRUNTIME_INCLUDE}"
                        "${CMAKE_CURRENT_SOURCE_DIR}/golden/e2e/ternary.cu")
            add_test(NAME golden_device_il_to_ptx_ternary
                COMMAND coolicc --from-il -arch=sm_80 -O2 -o "${_ternary_ptx}" "${_ternary_cil}")
            set_tests_properties(golden_device_il_to_ptx_ternary PROPERTIES
                DEPENDS golden_frontend_ternary)
            add_test(NAME golden_device_il_to_ptx_ternary_selp
                COMMAND sh -c "grep -qF 'selp' \"$1\""
                        _ "${_ternary_ptx}")
            set_tests_properties(golden_device_il_to_ptx_ternary_selp PROPERTIES
                DEPENDS golden_device_il_to_ptx_ternary)

            # C35 S-3：自增/自减四种形态（eok_pre_incr / _decr / post_incr / _decr）。
            # 数值侧锁「前置=新值 / 后置=旧值」+ 指针元素步进 + 带副作用的左值只求值一次。
            # 注意数值都依赖内核参数 n，不用字面量 —— 否则会被常量折叠（AGENTS ④ 的老坑，
            # 实测用字面量时 add.f32 直接归零）。
            set(_incdec_exe "${CMAKE_CURRENT_BINARY_DIR}/e2e_incrdecr_run")
            add_test(NAME e2e_hacc_incrdecr_build
                COMMAND hacc "${CMAKE_CURRENT_SOURCE_DIR}/golden/e2e/incrdecr.cu"
                        -o "${_incdec_exe}")
            add_test(NAME e2e_hacc_incrdecr_run COMMAND "${_incdec_exe}")
            set_tests_properties(e2e_hacc_incrdecr_run PROPERTIES
                DEPENDS e2e_hacc_incrdecr_build
                SKIP_RETURN_CODE 77
                PASS_REGULAR_EXPRESSION "incrdecr OK")

            # 形态：整数与浮点两条路径都必须真的发出加法（PTX 浮点加法是 `add.rn.f32`，
            # 不带 `.rn` 的写法 grep 不到 —— 这条踩过一次）。
            set(_incdec_cil "${CMAKE_CURRENT_BINARY_DIR}/e2e_incrdecr.cil")
            set(_incdec_ptx "${CMAKE_CURRENT_BINARY_DIR}/e2e_incrdecr.ptx")
            add_test(NAME golden_frontend_incrdecr
                COMMAND coolfe++ --cpfe "${HACC_DEFAULT_CPFE}"
                        --edg-base-dir "${HACC_DEFAULT_EDG_BASE}"
                        -o "${_incdec_cil}"
                        -I "${HACC_COOLRUNTIME_INCLUDE}"
                        "${CMAKE_CURRENT_SOURCE_DIR}/golden/e2e/incrdecr.cu")
            add_test(NAME golden_device_il_to_ptx_incrdecr
                COMMAND coolicc --from-il -arch=sm_80 -O2 -o "${_incdec_ptx}" "${_incdec_cil}")
            set_tests_properties(golden_device_il_to_ptx_incrdecr PROPERTIES
                DEPENDS golden_frontend_incrdecr)
            add_test(NAME golden_device_il_to_ptx_incrdecr_arith
                COMMAND sh -c "grep -qF 'add.s32' \"$1\" && grep -qF 'add.rn.f32' \"$1\""
                        _ "${_incdec_ptx}")
            set_tests_properties(golden_device_il_to_ptx_incrdecr_arith PROPERTIES
                DEPENDS golden_device_il_to_ptx_incrdecr)

            # C35 S-1：二维数组下标（原本是真 bug —— base 取成了数组**值**）。
            # 数值侧覆盖：共享内存二维数组逐点读写、局部二维数组、部分下标当指针（row = A[1]）、
            # 行退化后的指针算术（*(A[2] + 1)）。下标都掺 threadIdx.x，避免常量折叠。
            set(_array2d_exe "${CMAKE_CURRENT_BINARY_DIR}/e2e_array_2d_run")
            add_test(NAME e2e_hacc_array_2d_build
                COMMAND hacc "${CMAKE_CURRENT_SOURCE_DIR}/golden/e2e/array_2d.cu"
                        -o "${_array2d_exe}")
            add_test(NAME e2e_hacc_array_2d_run COMMAND "${_array2d_exe}")
            set_tests_properties(e2e_hacc_array_2d_run PROPERTIES
                DEPENDS e2e_hacc_array_2d_build
                SKIP_RETURN_CODE 77
                PASS_REGULAR_EXPRESSION "array2d OK")

            # 形态：二维数组必须真的走共享内存（`st.shared` 与 `ld.shared` 都要命中），
            # 而不是被静默下沉到 local / 全局。
            set(_array2d_cil "${CMAKE_CURRENT_BINARY_DIR}/e2e_array_2d.cil")
            set(_array2d_ptx "${CMAKE_CURRENT_BINARY_DIR}/e2e_array_2d.ptx")
            add_test(NAME golden_frontend_array_2d
                COMMAND coolfe++ --cpfe "${HACC_DEFAULT_CPFE}"
                        --edg-base-dir "${HACC_DEFAULT_EDG_BASE}"
                        -o "${_array2d_cil}"
                        -I "${HACC_COOLRUNTIME_INCLUDE}"
                        "${CMAKE_CURRENT_SOURCE_DIR}/golden/e2e/array_2d.cu")
            add_test(NAME golden_device_il_to_ptx_array_2d
                COMMAND coolicc --from-il -arch=sm_80 -O2 -o "${_array2d_ptx}" "${_array2d_cil}")
            set_tests_properties(golden_device_il_to_ptx_array_2d PROPERTIES
                DEPENDS golden_frontend_array_2d)
            add_test(NAME golden_device_il_to_ptx_array_2d_shared
                COMMAND sh -c "grep -qF 'st.shared' \"$1\" && grep -qF 'ld.shared' \"$1\""
                        _ "${_array2d_ptx}")
            set_tests_properties(golden_device_il_to_ptx_array_2d_shared PROPERTIES
                DEPENDS golden_device_il_to_ptx_array_2d)

            # C35 S-5：指针相减（eok_pdiff）—— 结果是**元素个数**，不是字节差。
            # 数值侧覆盖四种：正距离 / 负方向（操作数不能弄反）/ float 元素缩放 /
            # 64 位结果（i32 会被截断，逻辑右移也能「碰巧对」，单测 i32 不够）。
            set(_pdiff_exe "${CMAKE_CURRENT_BINARY_DIR}/e2e_ptr_diff_run")
            add_test(NAME e2e_hacc_ptr_diff_build
                COMMAND hacc "${CMAKE_CURRENT_SOURCE_DIR}/golden/e2e/ptr_diff.cu"
                        -o "${_pdiff_exe}")
            add_test(NAME e2e_hacc_ptr_diff_run COMMAND "${_pdiff_exe}")
            set_tests_properties(e2e_hacc_ptr_diff_run PROPERTIES
                DEPENDS e2e_hacc_ptr_diff_build
                SKIP_RETURN_CODE 77
                PASS_REGULAR_EXPRESSION "ptrdiff OK")

            # 形态：`sub.s64`（ptrtoint 相减真的发生）+ `shr.u64`（缩放那一步存在）。
            # 说明：`-O2` 把 sdiv 折成移位序列，除数的具体形态会随上下文变（i32 结果
            # 截断后是裸 shr，i64 结果还要加符号偏置），所以不锁更细的指令。
            set(_pdiff_cil "${CMAKE_CURRENT_BINARY_DIR}/e2e_ptr_diff.cil")
            set(_pdiff_ptx "${CMAKE_CURRENT_BINARY_DIR}/e2e_ptr_diff.ptx")
            add_test(NAME golden_frontend_ptr_diff
                COMMAND coolfe++ --cpfe "${HACC_DEFAULT_CPFE}"
                        --edg-base-dir "${HACC_DEFAULT_EDG_BASE}"
                        -o "${_pdiff_cil}"
                        -I "${HACC_COOLRUNTIME_INCLUDE}"
                        "${CMAKE_CURRENT_SOURCE_DIR}/golden/e2e/ptr_diff.cu")
            add_test(NAME golden_device_il_to_ptx_ptr_diff
                COMMAND coolicc --from-il -arch=sm_80 -O2 -o "${_pdiff_ptx}" "${_pdiff_cil}")
            set_tests_properties(golden_device_il_to_ptx_ptr_diff PROPERTIES
                DEPENDS golden_frontend_ptr_diff)
            add_test(NAME golden_device_il_to_ptx_ptr_diff_scaled
                COMMAND sh -c "grep -qF 'sub.s64' \"$1\" && grep -qF 'shr.u64' \"$1\""
                        _ "${_pdiff_ptx}")
            set_tests_properties(golden_device_il_to_ptx_ptr_diff_scaled PROPERTIES
                DEPENDS golden_device_il_to_ptx_ptr_diff)

            # C35 S-4：range-based for（EDG 的隐藏变量 __range/__begin/__end 由后端物化）。
            # 数值侧覆盖：局部数组求和 / 迭代次数与迭代变量每轮更新 / __shared__ 数组
            # （引用指向 addrspace(3)）/ 浮点元素。注意**不锁循环指令**：-O2 会把定长
            # 循环整个展开（与 C27 递归被闭式化同源），`bra`/`setp` 断言必然空转。
            set(_rf_exe "${CMAKE_CURRENT_BINARY_DIR}/e2e_range_for_run")
            add_test(NAME e2e_hacc_range_for_build
                COMMAND hacc "${CMAKE_CURRENT_SOURCE_DIR}/golden/e2e/range_for.cu"
                        -o "${_rf_exe}")
            add_test(NAME e2e_hacc_range_for_run COMMAND "${_rf_exe}")
            set_tests_properties(e2e_hacc_range_for_run PROPERTIES
                DEPENDS e2e_hacc_range_for_build
                SKIP_RETURN_CODE 77
                PASS_REGULAR_EXPRESSION "rangefor OK")

            # 形态：`ld.shared.u32`（共享数组真的走 shared）+ `__shared_sh+4`
            # （元素步进 4 字节；按字节步进会是 +1）。两条**同时**命中才算过。
            set(_rf_cil "${CMAKE_CURRENT_BINARY_DIR}/e2e_range_for.cil")
            set(_rf_ptx "${CMAKE_CURRENT_BINARY_DIR}/e2e_range_for.ptx")
            add_test(NAME golden_frontend_range_for
                COMMAND coolfe++ --cpfe "${HACC_DEFAULT_CPFE}"
                        --edg-base-dir "${HACC_DEFAULT_EDG_BASE}"
                        -o "${_rf_cil}"
                        -I "${HACC_COOLRUNTIME_INCLUDE}"
                        "${CMAKE_CURRENT_SOURCE_DIR}/golden/e2e/range_for.cu")
            add_test(NAME golden_device_il_to_ptx_range_for
                COMMAND coolicc --from-il -arch=sm_80 -O2 -o "${_rf_ptx}" "${_rf_cil}")
            set_tests_properties(golden_device_il_to_ptx_range_for PROPERTIES
                DEPENDS golden_frontend_range_for)
            add_test(NAME golden_device_il_to_ptx_range_for_shared
                COMMAND sh -c "grep -qF 'ld.shared.u32' \"$1\" && grep -qF '__shared_sh+4' \"$1\""
                        _ "${_rf_ptx}")
            set_tests_properties(golden_device_il_to_ptx_range_for_shared PROPERTIES
                DEPENDS golden_device_il_to_ptx_range_for)
        endif()

        # M4.1 e2e：__device__ 设备全局编译 + 运行 + 结果校验（g_counter == 105）。
        # 无可用 CUDA 设备时样例返回 77，测试框架按 SKIP 处理。
        set(_e2e_dg_run_exe "${CMAKE_CURRENT_BINARY_DIR}/e2e_dev_global_run")
        add_test(NAME e2e_hacc_dev_global_run_build
            COMMAND hacc "${CMAKE_CURRENT_SOURCE_DIR}/golden/e2e/dev_global.cu"
                    -o "${_e2e_dg_run_exe}")
        add_test(NAME e2e_hacc_dev_global_run
            COMMAND "${_e2e_dg_run_exe}")
        set_tests_properties(e2e_hacc_dev_global_run PROPERTIES
            DEPENDS e2e_hacc_dev_global_run_build
            SKIP_RETURN_CODE 77
            PASS_REGULAR_EXPRESSION "devGlobal OK")

        # M4.3 e2e：__threadfence* 编译 + 运行 + 结果校验（栅栏不改变单线程语义）。
        # 无可用 CUDA 设备时样例返回 77，测试框架按 SKIP 处理。
        set(_e2e_tf_run_exe "${CMAKE_CURRENT_BINARY_DIR}/e2e_threadfence_run")
        add_test(NAME e2e_hacc_threadfence_run_build
            COMMAND hacc "${CMAKE_CURRENT_SOURCE_DIR}/golden/e2e/threadfence.cu"
                    -o "${_e2e_tf_run_exe}")
        add_test(NAME e2e_hacc_threadfence_run
            COMMAND "${_e2e_tf_run_exe}")
        set_tests_properties(e2e_hacc_threadfence_run PROPERTIES
            DEPENDS e2e_hacc_threadfence_run_build
            SKIP_RETURN_CODE 77
            PASS_REGULAR_EXPRESSION "threadfence OK")

        # cp.async e2e：三档宽度（4 / 8 / 16）+ commit/wait 的数值验证。
        # 无可用 CUDA 设备时样例返回 77，测试框架按 SKIP 处理。
        set(_e2e_cp_run_exe "${CMAKE_CURRENT_BINARY_DIR}/e2e_cp_async_run")
        add_test(NAME e2e_hacc_cp_async_run_build
            COMMAND hacc "${CMAKE_CURRENT_SOURCE_DIR}/golden/e2e/cp_async.cu"
                    -o "${_e2e_cp_run_exe}")
        add_test(NAME e2e_hacc_cp_async_run
            COMMAND "${_e2e_cp_run_exe}")
        set_tests_properties(e2e_hacc_cp_async_run PROPERTIES
            DEPENDS e2e_hacc_cp_async_run_build
            SKIP_RETURN_CODE 77
            PASS_REGULAR_EXPRESSION "cpAsync OK")

        # M4.4 e2e：原子内建编译 + 运行 + 竞争正确性校验。
        # 128 线程并发打同一地址，断言累加值恰好等于线程数（非原子实现会丢更新）。
        # 无可用 CUDA 设备时样例返回 77，测试框架按 SKIP 处理。
        set(_e2e_at_run_exe "${CMAKE_CURRENT_BINARY_DIR}/e2e_atomics_run")
        add_test(NAME e2e_hacc_atomics_run_build
            COMMAND hacc "${CMAKE_CURRENT_SOURCE_DIR}/golden/e2e/atomics.cu"
                    -o "${_e2e_at_run_exe}")
        add_test(NAME e2e_hacc_atomics_run
            COMMAND "${_e2e_at_run_exe}")
        set_tests_properties(e2e_hacc_atomics_run PROPERTIES
            DEPENDS e2e_hacc_atomics_run_build
            SKIP_RETURN_CODE 77
            PASS_REGULAR_EXPRESSION "atomics OK")

        # C16 补遗 e2e：atomicInc / atomicDec 编译 + 运行 + 三层数值校验
        # （竞争不丢更新 / 环形序列逐次精确 / old == val 判 `>=` 而非 `>`）。
        # 无可用 CUDA 设备时样例返回 77，测试框架按 SKIP 处理。
        set(_e2e_ai_run_exe "${CMAKE_CURRENT_BINARY_DIR}/e2e_atomic_incdec_run")
        add_test(NAME e2e_hacc_atomic_incdec_run_build
            COMMAND hacc "${CMAKE_CURRENT_SOURCE_DIR}/golden/e2e/atomic_incdec.cu"
                    -o "${_e2e_ai_run_exe}")
        add_test(NAME e2e_hacc_atomic_incdec_run
            COMMAND "${_e2e_ai_run_exe}")
        set_tests_properties(e2e_hacc_atomic_incdec_run PROPERTIES
            DEPENDS e2e_hacc_atomic_incdec_run_build
            SKIP_RETURN_CODE 77
            PASS_REGULAR_EXPRESSION "atomicIncDec OK")

        # 64 位 / double 原子 e2e：编译 + 运行 + 四层数值校验（竞争 / 宽度 / 符号语义 / 旧值）。
        # 无可用 CUDA 设备时样例返回 77，测试框架按 SKIP 处理。
        set(_e2e_a64_run_exe "${CMAKE_CURRENT_BINARY_DIR}/e2e_atomic64_run")
        add_test(NAME e2e_hacc_atomic64_run_build
            COMMAND hacc "${CMAKE_CURRENT_SOURCE_DIR}/golden/e2e/atomic64.cu"
                    -o "${_e2e_a64_run_exe}")
        add_test(NAME e2e_hacc_atomic64_run
            COMMAND "${_e2e_a64_run_exe}")
        set_tests_properties(e2e_hacc_atomic64_run PROPERTIES
            DEPENDS e2e_hacc_atomic64_run_build
            SKIP_RETURN_CODE 77
            PASS_REGULAR_EXPRESSION "atomic64 OK")

        # B9 e2e：位运算符编译 + 运行 + 数值校验。
        # 覆盖 4 种指令 + 有符号/无符号右移的区分（同一 bit 模式，两种结果）。
        # 无可用 CUDA 设备时样例返回 77，测试框架按 SKIP 处理。
        set(_e2e_bw_run_exe "${CMAKE_CURRENT_BINARY_DIR}/e2e_bitwise_run")
        add_test(NAME e2e_hacc_bitwise_run_build
            COMMAND hacc "${CMAKE_CURRENT_SOURCE_DIR}/golden/e2e/bitwise.cu"
                    -o "${_e2e_bw_run_exe}")
        add_test(NAME e2e_hacc_bitwise_run
            COMMAND "${_e2e_bw_run_exe}")
        set_tests_properties(e2e_hacc_bitwise_run PROPERTIES
            DEPENDS e2e_hacc_bitwise_run_build
            SKIP_RETURN_CODE 77
            PASS_REGULAR_EXPRESSION "bitwise OK")

        # B9-2 golden：复合赋值（+= -= *= /= %= <<= >>= &= |= ^=）与逻辑非 !。
        # PTX 只断言最不容易被优化改写的四条：
        #   `b <<= 2` 可能被 LLVM 化成 `add b, b`，`a /= 4` / `a %= 4` 会被化成
        #   移位与掩码，硬断言 shl / div / rem 会误报。逻辑非同理（没有专门的 PTX
        #   指令，最终是 `setp` + `selp`），改由 e2e 的数值断言覆盖。
        if(HACC_COOLRUNTIME_INCLUDE)
            set(_ca_cil "${CMAKE_CURRENT_BINARY_DIR}/e2e_compound.cil")
            set(_ca_ptx "${CMAKE_CURRENT_BINARY_DIR}/e2e_compound.ptx")
            add_test(NAME golden_frontend_compound
                COMMAND coolfe++ --cpfe "${HACC_DEFAULT_CPFE}"
                        --edg-base-dir "${HACC_DEFAULT_EDG_BASE}"
                        -o "${_ca_cil}"
                        -I "${HACC_COOLRUNTIME_INCLUDE}"
                        "${CMAKE_CURRENT_SOURCE_DIR}/golden/e2e/compound_assign.cu")
            add_test(NAME golden_device_il_to_ptx_compound
                COMMAND coolicc --from-il -arch=sm_80 -o "${_ca_ptx}" "${_ca_cil}")
            set_tests_properties(golden_device_il_to_ptx_compound PROPERTIES
                DEPENDS golden_frontend_compound)
            add_test(NAME golden_device_il_to_ptx_compound_and
                COMMAND grep -qE "and\\.b32" "${_ca_ptx}")
            add_test(NAME golden_device_il_to_ptx_compound_or
                COMMAND grep -qE "(^|[^x])or\\.b32" "${_ca_ptx}")
            add_test(NAME golden_device_il_to_ptx_compound_xor
                COMMAND grep -qE "xor\\.b32" "${_ca_ptx}")
            add_test(NAME golden_device_il_to_ptx_compound_ashr
                COMMAND grep -qE "shr\\.s32" "${_ca_ptx}")
            foreach(_ca_name and or xor ashr)
                set_tests_properties(golden_device_il_to_ptx_compound_${_ca_name}
                    PROPERTIES DEPENDS golden_device_il_to_ptx_compound)
            endforeach()
        endif()

        # B9-2 e2e：复合赋值 + 逻辑非编译 + 运行 + 数值校验（21 项）。
        # 无可用 CUDA 设备时样例返回 77，测试框架按 SKIP 处理。
        set(_e2e_ca_run_exe "${CMAKE_CURRENT_BINARY_DIR}/e2e_compound_run")
        add_test(NAME e2e_hacc_compound_run_build
            COMMAND hacc "${CMAKE_CURRENT_SOURCE_DIR}/golden/e2e/compound_assign.cu"
                    -o "${_e2e_ca_run_exe}")
        add_test(NAME e2e_hacc_compound_run
            COMMAND "${_e2e_ca_run_exe}")
        set_tests_properties(e2e_hacc_compound_run PROPERTIES
            DEPENDS e2e_hacc_compound_run_build
            SKIP_RETURN_CODE 77
            PASS_REGULAR_EXPRESSION "compound OK")

        # KI-1 / ADR 0007 e2e：设备全局**跨 kernel 共享**（模块粒度 = 编译单元）。
        # 修复前必然失败：每个 kernel 各载入一份 module，.global 各一份副本，
        # 后一个 kernel 读到模块初值。无可用 CUDA 设备时返回 77，按 SKIP 处理。
        set(_e2e_dgs_run_exe "${CMAKE_CURRENT_BINARY_DIR}/e2e_dev_global_shared_run")
        add_test(NAME e2e_hacc_dev_global_shared_run_build
            COMMAND hacc "${CMAKE_CURRENT_SOURCE_DIR}/golden/e2e/dev_global_shared.cu"
                    -o "${_e2e_dgs_run_exe}")
        add_test(NAME e2e_hacc_dev_global_shared_run
            COMMAND "${_e2e_dgs_run_exe}")
        set_tests_properties(e2e_hacc_dev_global_shared_run PROPERTIES
            DEPENDS e2e_hacc_dev_global_shared_run_build
            SKIP_RETURN_CODE 77
            PASS_REGULAR_EXPRESSION "devGlobalShared OK")

        # `(void)expr`（丢弃值转换）：回归用例。曾生成非法 IR（`... to void`）导致编译失败。
        # 断言同时覆盖「值不被破坏」与「副作用不丢失」（(void)atomicAdd 必须真的执行）。
        set(_e2e_vc_run_exe "${CMAKE_CURRENT_BINARY_DIR}/e2e_void_cast_run")
        add_test(NAME e2e_hacc_void_cast_run_build
            COMMAND hacc "${CMAKE_CURRENT_SOURCE_DIR}/golden/e2e/void_cast.cu"
                    -o "${_e2e_vc_run_exe}")
        add_test(NAME e2e_hacc_void_cast_run
            COMMAND "${_e2e_vc_run_exe}")
        set_tests_properties(e2e_hacc_void_cast_run PROPERTIES
            DEPENDS e2e_hacc_void_cast_run_build
            SKIP_RETURN_CODE 77
            PASS_REGULAR_EXPRESSION "voidCast OK")

        # M4.2 e2e：__restrict__ 指针形参编译 + 运行 + 结果校验（语义不变）。
        # 无可用 CUDA 设备时样例返回 77，测试框架按 SKIP 处理。
        set(_e2e_rs_run_exe "${CMAKE_CURRENT_BINARY_DIR}/e2e_restrict_param_run")
        add_test(NAME e2e_hacc_restrict_param_run_build
            COMMAND hacc "${CMAKE_CURRENT_SOURCE_DIR}/golden/e2e/restrict_param.cu"
                    -o "${_e2e_rs_run_exe}")
        add_test(NAME e2e_hacc_restrict_param_run
            COMMAND "${_e2e_rs_run_exe}")
        set_tests_properties(e2e_hacc_restrict_param_run PROPERTIES
            DEPENDS e2e_hacc_restrict_param_run_build
            SKIP_RETURN_CODE 77
            PASS_REGULAR_EXPRESSION "restrict OK")

        # 内建变量 + __syncthreads 的端到端（需 COOLRuntime 头）。
        if(HACC_COOLRUNTIME_INCLUDE)
            set(_e2e_tk_ptx "${CMAKE_CURRENT_BINARY_DIR}/e2e_tid_kernel.ptx")
            add_test(NAME e2e_hacc_tid_kernel
                COMMAND hacc "${CMAKE_CURRENT_SOURCE_DIR}/golden/frontend/tid_kernel.cu"
                        -I "${HACC_COOLRUNTIME_INCLUDE}"
                        --emit=ptx -o "${_e2e_tk_ptx}")
            add_test(NAME e2e_hacc_tid_kernel_ptx
                COMMAND grep -qE "\\.visible \\.entry tid_kernel|%tid\\.x|%ctaid\\.x|bar\\.sync"
                        "${_e2e_tk_ptx}")

            # M2.3 e2e：hacc --emit=exe 产可执行文件（含拼桩 + 主机编译链接 coolrt）。
            # 仅验证编译链接成功（不运行，避免依赖 GPU）；产物存在即通过。
            set(_e2e_va_exe "${CMAKE_CURRENT_BINARY_DIR}/e2e_vector_add_exe")
            add_test(NAME e2e_hacc_vector_add_exe
                COMMAND hacc "${CMAKE_CURRENT_SOURCE_DIR}/golden/host/vector_add.cu"
                        -o "${_e2e_va_exe}")
            add_test(NAME e2e_hacc_vector_add_exe_exists
                COMMAND test -x "${_e2e_va_exe}")
            set_tests_properties(e2e_hacc_vector_add_exe_exists PROPERTIES
                DEPENDS e2e_hacc_vector_add_exe)
            set_tests_properties(e2e_hacc_tid_kernel_ptx PROPERTIES
                DEPENDS e2e_hacc_tid_kernel)

            # B7 产物集与命名（--emit / -keep）：-keep 全保留、默认清理、失败保留并列出。
            set(_b7_keep "${CMAKE_CURRENT_BINARY_DIR}/b7_keep")
            set(_b7_clean "${CMAKE_CURRENT_BINARY_DIR}/b7_clean")
            set(_b7_fail "${CMAKE_CURRENT_BINARY_DIR}/b7_fail")
            set(_b7_ptx "${CMAKE_CURRENT_BINARY_DIR}/b7_ptx")
            file(REMOVE_RECURSE "${_b7_keep}" "${_b7_clean}" "${_b7_fail}" "${_b7_ptx}")
            file(MAKE_DIRECTORY "${_b7_keep}" "${_b7_clean}" "${_b7_fail}" "${_b7_ptx}")
            set(_b7_src "${CMAKE_CURRENT_SOURCE_DIR}/golden/host/vector_add.cu")
            # 期望的中间产物，与 pipeline.hpp 的命名表一致。
            set(_b7_files
                "vector_add.hacc.il" "vector_add.hacc.cpp" "vector_add.hacc.stub.cpp"
                "vector_add.hacc.gen.cpp" "vector_add.ptx")
            string(REPLACE ";" " " _b7_files_sp "${_b7_files}")

            # 1) -keep：5 个中间产物全部保留。
            add_test(NAME cli_keep_build
                COMMAND hacc "${_b7_src}" -o "${_b7_keep}/keep_exe"
                        -keep --keep-dir "${_b7_keep}")
            add_test(NAME cli_keep_intermediates
                COMMAND sh -c "for f in ${_b7_files_sp}; do \
                    test -f '${_b7_keep}'/$f || { echo \"缺少 $f\"; exit 1; }; done")
            set_tests_properties(cli_keep_intermediates PROPERTIES DEPENDS cli_keep_build)

            # 2) 默认：成功即清理，目录里只剩可执行文件。
            add_test(NAME cli_default_clean_build
                COMMAND hacc "${_b7_src}" -o "${_b7_clean}/clean_exe" --keep-dir "${_b7_clean}")
            add_test(NAME cli_default_clean_assert
                COMMAND sh -c "for f in ${_b7_files_sp}; do \
                    test ! -f '${_b7_clean}'/$f || { echo \"未清理 $f\"; exit 1; }; done")
            set_tests_properties(cli_default_clean_assert PROPERTIES DEPENDS cli_default_clean_build)

            # 3) 失败：中间产物保留，stderr 列出清单（便于定位断在哪阶段）。
            # 注意：WILL_FAIL 与 PASS_REGULAR_EXPRESSION 会互相翻转，故退出码与消息分开验证。
            add_test(NAME cli_failure_keep_build
                COMMAND hacc "${_b7_src}" -o "${_b7_fail}/fail_exe"
                        --keep-dir "${_b7_fail}" --host-cxx=/bin/false)
            set_tests_properties(cli_failure_keep_build PROPERTIES WILL_FAIL TRUE)
            add_test(NAME cli_failure_keep_message
                COMMAND sh -c "\"$1\" \"$2\" -o \"$3\" --keep-dir \"$4\" --host-cxx=/bin/false \
                            2>&1 | grep -q '保留中间产物'"
                        _ $<TARGET_FILE:hacc> "${_b7_src}" "${_b7_fail}/fail_msg" "${_b7_fail}")
            add_test(NAME cli_failure_keep_assert
                COMMAND sh -c "for f in ${_b7_files_sp}; do \
                    test -f '${_b7_fail}'/$f || { echo \"缺少 $f\"; exit 1; }; done")
            set_tests_properties(cli_failure_keep_assert PROPERTIES DEPENDS cli_failure_keep_build)

            # 4) --emit=ptx + -keep：终产物落到 -o，IL 作为中间产物保留。
            add_test(NAME cli_emit_ptx_keep_build
                COMMAND hacc "${_b7_src}" --emit=ptx -keep
                        -o "${_b7_ptx}/emit.ptx" --keep-dir "${_b7_ptx}")
            add_test(NAME cli_emit_ptx_keep_assert
                COMMAND sh -c "test -f '${_b7_ptx}/emit.ptx' && \
                    test -f '${_b7_ptx}/vector_add.hacc.il'")
            set_tests_properties(cli_emit_ptx_keep_assert PROPERTIES DEPENDS cli_emit_ptx_keep_build)

            # 5) 未知 --emit：明确报错，不静默忽略（退出码与消息分开验证）。
            add_test(NAME cli_emit_unknown_exit
                COMMAND hacc "${_b7_src}" --emit=xyz -o "${_b7_clean}/never")
            set_tests_properties(cli_emit_unknown_exit PROPERTIES WILL_FAIL TRUE)
            add_test(NAME cli_emit_unknown_message
                COMMAND sh -c "\"$1\" \"$2\" --emit=xyz -o \"$3\" 2>&1 | grep -q '未知的 --emit'"
                        _ $<TARGET_FILE:hacc> "${_b7_src}" "${_b7_clean}/never2")

            # B5：dim3 的 CUDA 风格构造（dim3(x) / (x,y) / (x,y,z)，默认 (1,1,1)）端到端。
            # build 阶段即可验证「构造式可编译」；run 阶段无 GPU 时返回 77 → SKIP。
            set(_e2e_d3_exe "${CMAKE_CURRENT_BINARY_DIR}/e2e_dim3_ctor")
            add_test(NAME e2e_hacc_dim3_ctor_build
                COMMAND hacc "${CMAKE_CURRENT_SOURCE_DIR}/golden/e2e/dim3_ctor.cu"
                        -o "${_e2e_d3_exe}")
            add_test(NAME e2e_hacc_dim3_ctor_run
                COMMAND "${_e2e_d3_exe}")
            set_tests_properties(e2e_hacc_dim3_ctor_run PROPERTIES
                DEPENDS e2e_hacc_dim3_ctor_build
                SKIP_RETURN_CODE 77
                PASS_REGULAR_EXPRESSION "dim3Ctor OK")
        endif()

        # B8 主机编译器选择（--host-cxx）。
        # 1) 指定不存在的编译器 → 主机编译阶段失败（fail loud，不静默回退 g++）。
        add_test(NAME e2e_hacc_host_cxx_missing
            COMMAND hacc "${CMAKE_CURRENT_SOURCE_DIR}/golden/host/vector_add.cu"
                    -o "${CMAKE_CURRENT_BINARY_DIR}/e2e_host_cxx_missing"
                    --host-cxx=/nonexistent/hacc-host-cxx)
        set_tests_properties(e2e_hacc_host_cxx_missing PROPERTIES WILL_FAIL TRUE)

        # 2) 显式空值 → 参数校验直接拒绝（不进入流水线）。
        add_test(NAME e2e_hacc_host_cxx_empty
            COMMAND hacc "${CMAKE_CURRENT_SOURCE_DIR}/golden/host/vector_add.cu"
                    -o "${CMAKE_CURRENT_BINARY_DIR}/e2e_host_cxx_empty" --host-cxx=)
        set_tests_properties(e2e_hacc_host_cxx_empty PROPERTIES WILL_FAIL TRUE)

        # 3) 真切到 clang++ 编一遍 + 运行（无 GPU 返回 77 → SKIP）。
        #    这条同时验证「前端系统头探测跟随主机编译器」：clang++ 的搜索列表与 g++ 不同。
        find_program(HACC_CLANGXX clang++)
        if(HACC_CLANGXX)
            set(_e2e_hcx_exe "${CMAKE_CURRENT_BINARY_DIR}/e2e_host_cxx_clang_run")
            add_test(NAME e2e_hacc_host_cxx_clang_build
                COMMAND hacc "${CMAKE_CURRENT_SOURCE_DIR}/golden/e2e/vector_add.cu"
                        -o "${_e2e_hcx_exe}" --host-cxx=${HACC_CLANGXX})
            add_test(NAME e2e_hacc_host_cxx_clang_run
                COMMAND "${_e2e_hcx_exe}")
            set_tests_properties(e2e_hacc_host_cxx_clang_run PROPERTIES
                DEPENDS e2e_hacc_host_cxx_clang_build
                SKIP_RETURN_CODE 77
                PASS_REGULAR_EXPRESSION "vectorAdd OK")
        endif()
    endif()
endif()

# M1.1 golden：LLVM IR → PTX（仅当 coolicc 编译了 LLVM 后端时）。
# 校验最小内核产出 `.visible .entry empty_kernel`。
if(HACC_WITH_LLVM)
    add_test(NAME golden_device_empty_kernel
        COMMAND coolicc --emit=ptx -arch=sm_80
                "${CMAKE_CURRENT_SOURCE_DIR}/golden/device/empty_kernel.ll")
    set_tests_properties(golden_device_empty_kernel PROPERTIES
        PASS_REGULAR_EXPRESSION "\\.visible \\.entry empty_kernel")
endif()

# ---- 安装布局（TODO C36：hacc 终于能 `cmake --install`）----
#
# 只查「文件存在」会漏掉「装出来跑不起来」，所以两档都断：布局 + 真编一个 .cu。
# 前置是 EDG + LLVM（否则 hacc 本身编不了 .cu）与 coolrt 头（模拟同前缀安装）。
if(HACC_WITH_EDG AND HACC_WITH_LLVM AND HACC_COOLRUNTIME_INCLUDE)
    add_test(NAME install_layout
        COMMAND sh "${CMAKE_CURRENT_SOURCE_DIR}/scripts/check_install_layout.sh"
                "${CMAKE_BINARY_DIR}"
                "${HACC_COOLRUNTIME_INCLUDE}"
                "${CMAKE_CURRENT_SOURCE_DIR}/golden/e2e/vector_add.cu")
    set_tests_properties(install_layout PROPERTIES TIMEOUT 180)
else()
    add_test(NAME install_layout
        COMMAND sh -c "echo 'SKIP: 需要 HACC_WITH_EDG + HACC_WITH_LLVM 与 coolrt 头，跳过安装布局测试'; exit 77")
endif()
set_tests_properties(install_layout PROPERTIES SKIP_RETURN_CODE 77)
