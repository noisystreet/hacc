// coolicc：hacc 的设备端编译器（对标 nvcc 的 cicc）。
//
// 独立可执行：消费 coolfe++ 产出的 EDG IL，降为 LLVM IR → NVPTX → PTX
// （见 docs/compiler-implementation-plan.md §6.1、§6.3）。
//
// M1.1：打通「LLVM IR → PTX」这一跳（NVPTX 后端）。EDG IL 解析（M1.2）尚未接入，
//       故当前以 --emit=ptx 从文件/stdin 读入 LLVM IR 文本并发射 PTX，用于验证后端链路。
#include <cstdio>
#include <cstring>
#include <fstream>
#include <iostream>
#include <sstream>
#include <string>
#include <vector>

#include "device/il_read_backend.hpp"
#include "device/il_to_llvm.hpp"
#include "device/nvptx_backend.hpp"
#include "support/version.hpp"

namespace {

constexpr const char* kUsage =
    "coolicc —— hacc 设备端编译器（对标 cicc，LLVM/NVPTX）。\n"
    "用法: coolicc [选项] [input]\n"
    "  --emit=ptx      发射 PTX（M1.1；输入为 LLVM IR 文本）\n"
    "  --emit=il-list  读回 EDG 二进制 IL（.cil），列出 file scope 的 routine（M1.2.1）\n"
    "  --emit=llvm-ir  --from-il 时输出 LLVM IR 文本而非 PTX（M4.2；用于属性降级的 IR 层校验）\n"
    "  --from-il       输入为 EDG 二进制 IL（.cil），先翻译为 LLVM IR 再发射（M1.2.2）\n"
    "  -arch=sm_XX     目标架构（默认 sm_80，见 B1）\n"
    "  -O0..-O3        IR 优化级别（默认 -O0：保持翻译层原样，便于形态断言）\n"
    "  -o <file>       输出文件（默认 stdout）\n"
    "  --version       打印版本\n"
    "  -h, --help      打印本帮助\n"
    "\n"
    "M1.1：--emit=ptx 输入为 LLVM IR 文本（省略 input 则读 stdin）。\n"
    "M1.2.1：--emit=il-list 输入为 EDG 二进制 IL（.cil）。\n"
    "M1.2.2：--emit=ptx --from-il 输入为 EDG 二进制 IL（.cil），翻译为 LLVM IR 后发射。\n";

std::string read_all(std::istream& in) {
    std::ostringstream ss;
    ss << in.rdbuf();
    return ss.str();
}

// 命令行选项。
struct Options {
    std::string input_path;
    std::string output_path;
    std::string emit = "ptx";  // 默认发射 PTX（M1.1）
    bool from_il = false;      // M1.2.2：输入为 EDG 二进制 IL（.cil）
    hacc::device::NvptxOptions nvptx;
};

// 解析**代码生成选项**：`-arch=sm_XX` 与 `-O<n>`（0..3）。命中返回 true。
//
// `-O` 默认 **0**：golden 形态断言依赖「翻译层原样出产物」—— 一优化，`and`/`or`/`xor`
// 这类会被常量折叠，形态断言就抓不到「某内建确实映射成了某条 PTX」（实测 13 条会红，
// 而数值 e2e 全过）。hacc 驱动在端到端编译时显式传 -O2 拿性能（C27）。
bool parse_codegen_option(const char* a, hacc::device::NvptxOptions* nvptx) {
    if (std::strncmp(a, "-arch=", 6) == 0) {
        nvptx->arch = a + 6;
        return true;
    }
    if (std::strncmp(a, "-O", 2) != 0) {
        return false;
    }
    if (a[2] < '0' || a[2] > '3' || a[3] != '\0') {
        return false;
    }
    nvptx->opt_level = a[2] - '0';
    return true;
}

// 处理立即返回的选项（--version / -h / --help）。
// 命中则打印并返回 true（调用方应 return 0）。
bool handle_immediate_option(const char* a) {
    if (std::strcmp(a, "--version") == 0) {
        std::printf("coolicc %s\n", hacc::version());
        return true;
    }
    if (std::strcmp(a, "-h") == 0 || std::strcmp(a, "--help") == 0) {
        std::fputs(kUsage, stdout);
        return true;
    }
    return false;
}

// 解析 --emit=<mode>。合法返回 true 并写 *emit_out；非法打印错误并返回 false。
bool parse_emit_mode(const char* mode, std::string* emit_out) {
    // 一期支持 ptx（M1.1）/ il-list（M1.2.1）/ llvm-ir（M4.2，IR 层校验）；cubin 属后续阶段（M6）。
    if (std::strcmp(mode, "ptx") != 0 && std::strcmp(mode, "il-list") != 0 &&
        std::strcmp(mode, "llvm-ir") != 0) {
        std::fprintf(stderr, "coolicc: 暂不支持 --emit=%s（一期仅 ptx / il-list / llvm-ir）\n",
                     mode);
        return false;
    }
    *emit_out = mode;
    return true;
}

// 解析命令行。返回 0 表示继续；非 0 为应直接返回的退出码（--help/--version/错误）。
int parse_args(int argc, char** argv, Options* out) {
    for (int i = 1; i < argc; ++i) {
        const char* a = argv[i];
        if (handle_immediate_option(a)) {
            return 0;
        }
        if (parse_codegen_option(a, &out->nvptx)) {
            continue;
        }
        if (std::strcmp(a, "-o") == 0 && i + 1 < argc) {
            out->output_path = argv[++i];
            continue;
        }
        if (std::strcmp(a, "--from-il") == 0) {
            out->from_il = true;
            continue;
        }
        if (std::strncmp(a, "--emit=", 7) == 0) {
            if (!parse_emit_mode(a + 7, &out->emit)) {
                return 2;
            }
            continue;
        }
        if (a[0] == '-') {
            std::fprintf(stderr, "coolicc: 未知选项 %s\n", a);
            return 2;
        }
        out->input_path = a;
    }
    return -1;  // 继续执行
}

// 把文本写入 output_path（空则 stdout）。成功返回 true。
bool write_output(const std::string& text, const std::string& output_path) {
    if (output_path.empty()) {
        std::fwrite(text.data(), 1, text.size(), stdout);
        return true;
    }
    std::ofstream out(output_path, std::ios::binary);
    if (!out) {
        std::fprintf(stderr, "coolicc: 无法写入 %s\n", output_path.c_str());
        return false;
    }
    out << text;
    return true;
}

// M1.2.1：--emit=il-list 从 EDG 二进制 IL 读回并列出 routine。
int run_il_list(const Options& o) {
    if (o.input_path.empty()) {
        std::fprintf(stderr, "coolicc: --emit=il-list 需要输入 .cil 文件\n");
        return 2;
    }
    std::vector<hacc::device::IlRoutine> routines;
    std::string err;
    if (!hacc::device::list_routines(o.input_path, &routines, &err)) {
        std::fprintf(stderr, "coolicc: 读回 IL 失败: %s\n", err.c_str());
        return 1;
    }
    std::string out_text;
    for (const auto& r : routines) {
        out_text += r.name;
        if (r.is_kernel) {
            out_text += "  [kernel]";
        }
        out_text += '\n';
    }
    return write_output(out_text, o.output_path) ? 0 : 1;
}

// M1.2.2：--from-il 输入为 EDG 二进制 IL（.cil），先翻译为 LLVM IR 再发射。
int run_from_il(const Options& o) {
    if (o.input_path.empty()) {
        std::fprintf(stderr, "coolicc: --from-il 需要输入 .cil 文件\n");
        return 2;
    }
    std::string ptx;
    std::string err;
    if (!hacc::device::emit_ptx_from_il(o.input_path, o.nvptx, &ptx, &err)) {
        std::fprintf(stderr, "coolicc: IL → PTX 失败: %s\n", err.c_str());
        return 1;
    }
    return write_output(ptx, o.output_path) ? 0 : 1;
}

// M4.2：--emit=llvm-ir --from-il 输出 LLVM IR 文本（属性降级在 IR 层可见）。
int run_from_il_ir(const Options& o) {
    if (o.input_path.empty()) {
        std::fprintf(stderr, "coolicc: --emit=llvm-ir 需要 --from-il 与 .cil 输入\n");
        return 2;
    }
    std::string ir;
    std::string err;
    if (!hacc::device::emit_ir_from_il(o.input_path, &ir, &err)) {
        std::fprintf(stderr, "coolicc: IL → LLVM IR 失败: %s\n", err.c_str());
        return 1;
    }
    return write_output(ir, o.output_path) ? 0 : 1;
}

// M1.1：从文件/stdin 读入 LLVM IR 文本并发射 PTX。
int run_emit_ptx(const Options& o) {
    std::string ir;
    if (o.input_path.empty()) {
        ir = read_all(std::cin);
    } else {
        std::ifstream in(o.input_path, std::ios::binary);
        if (!in) {
            std::fprintf(stderr, "coolicc: 无法打开输入 %s\n", o.input_path.c_str());
            return 1;
        }
        ir = read_all(in);
    }

    std::string ptx;
    std::string err;
    if (!hacc::device::emit_ptx(ir, o.nvptx, &ptx, &err)) {
        std::fprintf(stderr, "coolicc: 发射 PTX 失败: %s\n", err.c_str());
        return 1;
    }
    return write_output(ptx, o.output_path) ? 0 : 1;
}

}  // namespace

int main(int argc, char** argv) {
    Options o;
    const int parse_rc = parse_args(argc, argv, &o);
    if (parse_rc >= 0) {
        return parse_rc;
    }

    if (o.emit == "il-list") {
        return run_il_list(o);
    }
    if (o.emit == "llvm-ir") {
        return run_from_il_ir(o);
    }
    if (o.from_il) {
        return run_from_il(o);
    }
    return run_emit_ptx(o);
}
