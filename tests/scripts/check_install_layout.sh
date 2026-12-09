#!/bin/sh
# 安装布局单测（TODO C36）：`cmake --install` 到临时前缀后，**装出来的**编译器必须能用，
# 而不是「只在构建树里能跑」。
#
# 用法：check_install_layout.sh <build_dir> <coolrt_include> <input.cu>
#   build_dir       已构建完成的 hacc build 目录（含 bin/hacc）
#   coolrt_include  coolruntime 的 include 目录（复制进临时前缀，模拟「同前缀安装」）
#   input.cu        用来冒烟编译的源（vector_add.cu：含 `<<<>>>` 与 main，覆盖面最广）
# 退出码：0 = 通过；1 = 失败。
#
# 两条断言（缺一条都算失败）：
#   1. **布局**：bin/{hacc,coolfe++,coolicc}、include/coolcc/hacc_runtime.h、
#      lib64/cmake/hacc/haccConfig{,-Version}.cmake 都在。
#   2. **真能用**：不带任何 `-I`、不设 `HACC_COOLRT_DIR`、从别的工作目录调用装出来的
#      hacc，把源编成 PTX，且 PTX 里有 `.target` 与 `.entry`。
#      第 2 条是重点 —— 只查文件存在会漏掉「装出来但跑不起来」，典型是驱动仍按构建树
#      的绝对路径找 coolrt 头（换台机器就直接废掉，且报错指向别处）。
set -eu

build_dir=${1:?用法: check_install_layout.sh <build_dir> <coolrt_include> <input.cu>}
coolrt_include=${2:?}
input=${3:?}

# 归一成绝对路径：后面要 cd 到别处再调 ${prefix}/bin/hacc，相对路径会失效。
case "${build_dir}" in
    /*) ;;
    *) build_dir="$(cd "${build_dir}" && pwd)" ;;
esac
case "${input}" in
    /*) ;;
    *) input="$(pwd)/${input}" ;;
esac

prefix="${build_dir}/tests/install_prefix"
log_dir="${build_dir}/tests"
rm -rf "${prefix}"
mkdir -p "${prefix}"

if ! cmake --install "${build_dir}" --prefix "${prefix}" > "${log_dir}/install.log" 2>&1; then
    echo "install FAILED: cmake --install 失败（日志 ${log_dir}/install.log）"
    sed -n '1,40p' "${log_dir}/install.log"
    exit 1
fi

# ---- 断言 1：布局 ----
bad=0
for f in bin/hacc bin/coolfe++ bin/coolicc \
         include/coolcc/hacc_runtime.h \
         lib64/cmake/hacc/haccConfig.cmake \
         lib64/cmake/hacc/haccConfigVersion.cmake; do
    if [ ! -e "${prefix}/${f}" ]; then
        echo "install FAILED: 缺少 ${f}（前缀 ${prefix}）"
        bad=1
    fi
done
if [ "${bad}" != 0 ]; then
    exit 1
fi

# ---- 断言 1b：包配置**真的能被 find_package 用起来** ----
# 只查文件存在是不够的：`haccConfig.cmake` 曾因用 configure_file 展开 `@PACKAGE_INIT@`
# （应为空串）导致 ${PACKAGE_PREFIX_DIR} 为空、算出的路径是 `/bin`，文件齐全但下游
# find_package 拿到的是不存在的路径 —— 只报一条 WARNING，静默坏掉。
#
# 注意**不能用 `cmake -P`（脚本模式）**：脚本模式不允许 `add_executable`，包配置里那句
# 导入目标会直接失败，测出来的是「探测方法不对」而不是「包坏了」。这里做一次真实 configure。
probe_dir="${prefix}/smoke/find_package"
mkdir -p "${probe_dir}"
cat > "${probe_dir}/CMakeLists.txt" <<'PROBE_CMAKE'
cmake_minimum_required(VERSION 3.15)
project(hacc_pkg_probe LANGUAGES NONE)
find_package(hacc CONFIG QUIET PATHS "@PREFIX@/lib64/cmake/hacc" "@PREFIX@/lib/cmake/hacc")
if(NOT TARGET hacc::hacc)
    message(FATAL_ERROR "find_package(hacc) 没有导出 hacc::hacc")
endif()
get_target_property(_hacc_loc hacc::hacc IMPORTED_LOCATION)
if(NOT _hacc_loc STREQUAL "@PREFIX@/bin/hacc")
    message(FATAL_ERROR "hacc::hacc 指向 ${_hacc_loc}，应为 @PREFIX@/bin/hacc")
endif()
message(STATUS "find_package OK: ${_hacc_loc}")
PROBE_CMAKE
sed -i "s|@PREFIX@|${prefix}|g" "${probe_dir}/CMakeLists.txt"
if ! cmake -S "${probe_dir}" -B "${probe_dir}/build" \
        > "${probe_dir}/find_package.log" 2>&1; then
    echo "install FAILED: haccConfig.cmake 不可用（日志 ${probe_dir}/find_package.log）"
    sed -n '1,40p' "${probe_dir}/find_package.log"
    exit 1
fi

# ---- 断言 2：装出来的编译器真能用 ----
# 把 coolrt 的头拷进同一前缀：等价于「coolrt 也装到 /usr/local/cool」。
cp -R "${coolrt_include}/cool" "${prefix}/include/cool"

work="${prefix}/smoke"
mkdir -p "${work}"
out="${work}/vector_add.ptx"
# 从 $work（不在任何构建树里）调用；显式清掉两个可能救场的环境变量。
if ! ( cd "${work}" && env -u HACC_COOLRT_DIR -u HACC_CPFE \
        "${prefix}/bin/hacc" "${input}" --emit=ptx -o "${out}" ) \
        > "${work}/hacc.log" 2>&1; then
    echo "install FAILED: 装出来的 hacc 编不过 ${input}（日志 ${work}/hacc.log）"
    sed -n '1,40p' "${work}/hacc.log"
    exit 1
fi
if ! grep -q '\.target' "${out}"; then
    echo "install FAILED: 产出的 PTX 里没有 .target"
    exit 1
fi
if ! grep -q '\.entry' "${out}"; then
    echo "install FAILED: 产出的 PTX 里没有 .entry"
    exit 1
fi

echo "installLayout OK: $(ls "${prefix}/bin" | tr '\n' ' ')→ ${out}"
