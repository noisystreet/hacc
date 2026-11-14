#include "device/nvptx_backend.hpp"

#include <memory>

#include "llvm/ADT/SmallString.h"
#include "llvm/Analysis/CGSCCPassManager.h"
#include "llvm/Analysis/LoopAnalysisManager.h"
#include "llvm/Analysis/TargetLibraryInfo.h"
#include "llvm/IR/LLVMContext.h"
#include "llvm/IR/LegacyPassManager.h"
#include "llvm/IR/Module.h"
#include "llvm/IR/PassManager.h"
#include "llvm/IR/Verifier.h"
#include "llvm/IRReader/IRReader.h"
#include "llvm/MC/TargetRegistry.h"
#include "llvm/Passes/OptimizationLevel.h"
#include "llvm/Passes/PassBuilder.h"
#include "llvm/Support/CodeGen.h"
#include "llvm/Support/SourceMgr.h"
#include "llvm/Support/TargetSelect.h"
#include "llvm/Support/raw_ostream.h"
#include "llvm/Target/TargetMachine.h"
#include "llvm/Target/TargetOptions.h"
#include "llvm/TargetParser/Host.h"

namespace hacc::device {
namespace {

// 把 "sm_80" 归一为 NVPTX 的 -mcpu 值（NVPTX 接受 "sm_80" 形式）。
std::string normalize_arch(const std::string& arch) {
    if (arch.empty()) return "sm_80";
    return arch;
}

}  // namespace

// 解析 LLVM IR 文本为 Module；失败时把诊断写入 *err_out 并返回 nullptr。
std::unique_ptr<llvm::Module> parse_ir_module(const std::string& llvm_ir, llvm::LLVMContext& ctx,
                                              std::string* err_out) {
    llvm::SMDiagnostic diag;
    std::unique_ptr<llvm::Module> mod =
        llvm::parseIR(llvm::MemoryBufferRef(llvm::StringRef(llvm_ir), "<hacc-ir>"), diag, ctx);
    if (!mod && err_out) {
        std::string msg;
        llvm::raw_string_ostream os(msg);
        diag.print("coolicc", os);
        *err_out = os.str();
    }
    return mod;
}

// 为 nvptx64-nvidia-cuda 创建目标机；失败时写 *err_out 并返回 nullptr。
std::unique_ptr<llvm::TargetMachine> make_nvptx_target_machine(const std::string& triple,
                                                               const std::string& cpu,
                                                               std::string* err_out) {
    std::string triple_err;
    const llvm::Target* target = llvm::TargetRegistry::lookupTarget(triple, triple_err);
    if (target == nullptr) {
        if (err_out) *err_out = "lookupTarget failed: " + triple_err;
        return nullptr;
    }
    llvm::TargetOptions target_opts;
    std::string features;
    auto tm = std::unique_ptr<llvm::TargetMachine>(
        target->createTargetMachine(triple, cpu, features, target_opts, llvm::Reloc::PIC_));
    if (!tm && err_out) *err_out = "createTargetMachine failed for cpu=" + cpu;
    return tm;
}

// 用目标机把 Module 发射为 PTX 文本；失败时写 *err_out 并返回 false。
bool emit_ptx_from_module(llvm::Module& mod, llvm::TargetMachine& tm, std::string* ptx_out,
                          std::string* err_out) {
    llvm::SmallString<0> ptx;
    llvm::raw_svector_ostream ptx_os(ptx);
    llvm::legacy::PassManager pm;
    if (tm.addPassesToEmitFile(pm, ptx_os, nullptr, llvm::CodeGenFileType::AssemblyFile)) {
        if (err_out) *err_out = "addPassesToEmitFile failed (no asm printer for target)";
        return false;
    }
    pm.run(mod);
    if (ptx_out) *ptx_out = std::string(ptx.str());
    return true;
}

// 跑 LLVM 的标准优化 pipeline（O2）。
//
// 用 PassBuilder 的**默认 per-module pipeline**，而不是自己拼 pass 列表：
// 这样 loop unroll / LICM / instcombine / GVN 等都按 LLVM 官方顺序来，
// 也不至于随 LLVM 版本漂移。
void optimize_module(llvm::Module& mod, llvm::TargetMachine& tm, int opt_level) {
    // `-O0` 直接返回：**形态断言依赖「翻译层原样出产物」**这一点。
    // 一优化，`and`/`or`/`xor` 这类会被常量折叠掉，golden 形态测试就抓不到
    // 「某内建确实映射成了某条 PTX」（实测 13 条会红，数值仍全对）。
    // 所以分档：golden 用 O0 验翻译，hacc 端到端用 O2 拿性能。
    if (opt_level <= 0) {
        return;
    }
    llvm::OptimizationLevel level = llvm::OptimizationLevel::O2;
    if (opt_level == 1) {
        level = llvm::OptimizationLevel::O1;
    } else if (opt_level >= 3) {
        level = llvm::OptimizationLevel::O3;
    }
    llvm::LoopAnalysisManager lam;
    llvm::FunctionAnalysisManager fam;
    llvm::CGSCCAnalysisManager cgam;
    llvm::ModuleAnalysisManager mam;
    llvm::PassBuilder pb(&tm);
    pb.registerModuleAnalyses(mam);
    pb.registerCGSCCAnalyses(cgam);
    pb.registerFunctionAnalyses(fam);
    pb.registerLoopAnalyses(lam);
    pb.crossRegisterProxies(lam, fam, cgam, mam);
    llvm::ModulePassManager mpm = pb.buildPerModuleDefaultPipeline(level);
    mpm.run(mod, mam);
}

bool emit_ptx(const std::string& llvm_ir, const NvptxOptions& opts, std::string* ptx_out,
              std::string* err_out) {
    // 初始化 NVPTX 目标（幂等；多次调用安全）。
    LLVMInitializeNVPTXTargetInfo();
    LLVMInitializeNVPTXTarget();
    LLVMInitializeNVPTXTargetMC();
    LLVMInitializeNVPTXAsmPrinter();

    llvm::LLVMContext ctx;
    std::unique_ptr<llvm::Module> mod = parse_ir_module(llvm_ir, ctx, err_out);
    if (!mod) {
        return false;
    }

    // 目标三元组：nvptx64-nvidia-cuda（方案 §6.1）。
    mod->setTargetTriple("nvptx64-nvidia-cuda");

    std::string cpu = normalize_arch(opts.arch);
    auto tm = make_nvptx_target_machine(mod->getTargetTriple(), cpu, err_out);
    if (!tm) {
        return false;
    }
    mod->setDataLayout(tm->createDataLayout());

    if (llvm::verifyModule(*mod, &llvm::errs())) {
        if (err_out) *err_out = "module verification failed";
        return false;
    }

    // C27：优化 pipeline。此前 hacc **不做任何 IR 优化** —— parse 完直接
    // addPassesToEmitFile，等价 -O0：循环不展开、无 LICM/instcombine/GVN。
    // 这是 SGEMM 只能跑到峰值 ~5% 的根因（C26 实测）。
    optimize_module(*mod, *tm, opts.opt_level);

    return emit_ptx_from_module(*mod, *tm, ptx_out, err_out);
}

}  // namespace hacc::device
