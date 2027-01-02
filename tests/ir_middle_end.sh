#!/bin/sh
set -eu

BUILD=${BUILD:-build/ir-middle-end}
ZINCC=${ZINCC:-bin/zincc}
CLANG=${CLANG:-clang}
LLVM_RUNTIME=${LLVM_RUNTIME:-runtime/zinc_runtime.ll}

mkdir -p "$BUILD"
# A loop-local aggregate used to reserve a new stack slot per iteration.
# Keep optimization off so LLVM cannot mask an unbounded stack allocation.
"$ZINCC" tests/core/loop_stack.zn "$BUILD/loop_stack.ll"
"$CLANG" -Wno-override-module -O0 "$BUILD/loop_stack.ll" "$LLVM_RUNTIME" -o "$BUILD/loop_stack"
(ulimit -s 512 && "$BUILD/loop_stack")

IR="$BUILD/optimizer.ll"
BIN="$BUILD/optimizer"

"$ZINCC" tests/core/ir_optimizer.zn "$IR"

# The Zinc middle-end should fold both the integer expression and the
# compile-time condition before LLVM lowering sees them. Mem2reg may remove the
# old stack store entirely, so assert the folded result instead of stack shape.
grep -q 'ret i32 5' "$IR"
if grep -q 'add i32 2, 3' "$IR"; then
    echo 'IR optimizer failed to fold integer addition' >&2
    exit 1
fi
if grep -q 'icmp .* i32 1, 1' "$IR"; then
    echo 'IR optimizer failed to fold constant comparison' >&2
    exit 1
fi
if grep -q 'br i1 1' "$IR"; then
    echo 'IR optimizer failed to simplify constant conditional branch' >&2
    exit 1
fi
grep -q 'br label %if.then' "$IR"

DEAD_BODY="$BUILD/dead_math.ll"
sed -n '/^define i32 @dead_math/,/^}/p' "$IR" > "$DEAD_BODY"
if grep -q ' add i32 ' "$DEAD_BODY"; then
    echo 'IR DCE failed to remove dead integer computation' >&2
    exit 1
fi

LOAD_BODY="$BUILD/local_load.ll"
sed -n '/^define i32 @local_load/,/^}/p' "$IR" > "$LOAD_BODY"
if grep -q ' load i32' "$LOAD_BODY"; then
    echo 'IR load forwarding failed to remove redundant load' >&2
    exit 1
fi
grep -q 'ret i32 9' "$LOAD_BODY"

PROMOTED_BODY="$BUILD/promoted_local.ll"
sed -n '/^define i32 @promoted_local/,/^}/p' "$IR" > "$PROMOTED_BODY"
if grep -q ' alloca ' "$PROMOTED_BODY"; then
    echo 'single-block mem2reg left promotable alloca' >&2
    exit 1
fi
if grep -q ' load ' "$PROMOTED_BODY"; then
    echo 'single-block mem2reg left promotable load' >&2
    exit 1
fi
if grep -q ' store ' "$PROMOTED_BODY"; then
    echo 'single-block mem2reg left promotable store' >&2
    exit 1
fi

BRANCH_BODY="$BUILD/promoted_branch.ll"
sed -n '/^define i32 @promoted_branch/,/^}/p' "$IR" > "$BRANCH_BODY"
if grep -q ' alloca ' "$BRANCH_BODY"; then
    echo 'multi-block mem2reg left promotable alloca' >&2
    exit 1
fi
if grep -q ' load ' "$BRANCH_BODY"; then
    echo 'multi-block mem2reg left promotable load' >&2
    exit 1
fi
if grep -q ' store ' "$BRANCH_BODY"; then
    echo 'multi-block mem2reg left promotable store' >&2
    exit 1
fi
if ! grep -q ' phi i32 ' "$BRANCH_BODY"; then
    echo 'multi-block mem2reg failed to emit join phi' >&2
    exit 1
fi

LOOP_BODY="$BUILD/promoted_loop.ll"
sed -n '/^define i32 @promoted_loop/,/^}/p' "$IR" > "$LOOP_BODY"
if grep -q ' alloca ' "$LOOP_BODY"; then
    echo 'loop mem2reg left promotable alloca' >&2
    exit 1
fi
if grep -q ' load ' "$LOOP_BODY"; then
    echo 'loop mem2reg left promotable load' >&2
    exit 1
fi
if grep -q ' store ' "$LOOP_BODY"; then
    echo 'loop mem2reg left promotable store' >&2
    exit 1
fi
LOOP_PHI_COUNT=$(grep -c ' phi i32 ' "$LOOP_BODY" || true)
if [ "$LOOP_PHI_COUNT" -lt 2 ]; then
    echo 'loop mem2reg failed to emit induction/state phis' >&2
    exit 1
fi

SCCP_BODY="$BUILD/sccp_join_constant.ll"
sed -n '/^define i32 @sccp_join_constant/,/^}/p' "$IR" > "$SCCP_BODY"
grep -q 'ret i32 11' "$SCCP_BODY"
if grep -q 'ret i32 99' "$SCCP_BODY"; then
    echo 'SCCP/CFG cleanup left dead constant false branch' >&2
    exit 1
fi
if grep -q 'icmp .* i32 7, 7' "$SCCP_BODY"; then
    echo 'SCCP failed to fold post-mem2reg constant comparison' >&2
    exit 1
fi

GVN_BODY="$BUILD/gvn_duplicate.ll"
sed -n '/^define i32 @gvn_duplicate/,/^}/p' "$IR" > "$GVN_BODY"
GVN_ADD_COUNT=$(grep -c ' add i32 ' "$GVN_BODY" || true)
if [ "$GVN_ADD_COUNT" -ne 2 ]; then
    echo "GVN expected two integer adds after CSE, found $GVN_ADD_COUNT" >&2
    exit 1
fi

# LICM should move the loop-invariant base+3 calculation into the unique
# preheader, before the generated while.cond label. The loop state additions
# remain in the body.
LICM_BODY="$BUILD/licm_loop.ll"
sed -n '/^define i32 @licm_loop/,/^}/p' "$IR" > "$LICM_BODY"
LICM_INV_LINE=$(grep -n ' add i32 .*3' "$LICM_BODY" | head -n 1 | cut -d: -f1 || true)
LICM_COND_LINE=$(grep -n 'while\.cond\.' "$LICM_BODY" | head -n 1 | cut -d: -f1 || true)
if [ -z "$LICM_INV_LINE" ] || [ -z "$LICM_COND_LINE" ]; then
    echo 'LICM regression could not locate invariant expression or loop header' >&2
    exit 1
fi
if [ "$LICM_INV_LINE" -ge "$LICM_COND_LINE" ]; then
    echo 'LICM failed to hoist loop-invariant addition into preheader' >&2
    exit 1
fi

MAIN_BODY="$BUILD/main.ll"
sed -n '/^define i32 @main/,/^}/p' "$IR" > "$MAIN_BODY"
if grep -q 'call i32 @local_load' "$MAIN_BODY"; then
    echo 'IR CFG reachability failed to prune unreachable if.else block' >&2
    exit 1
fi
if grep -q 'call i32 @puts' "$IR"; then
    echo 'IR CFG pruning failed to remove unreachable print' >&2
    exit 1
fi
if grep -q '^dead\.' "$IR"; then
    echo 'IR CFG pruning left an unreachable dead block' >&2
    exit 1
fi

"$CLANG" -Wno-override-module -O2 "$IR" "$LLVM_RUNTIME" -o "$BIN"
set +e
"$BIN"
rc=$?
set -e
if [ "$rc" -ne 5 ]; then
    echo "optimized program returned $rc, expected 5" >&2
    exit 1
fi

# Keep validation and analysis wired through the whole middle-end.
grep -q 'ir_validate_function raw' compiler/src/ir/ir.zn
grep -q 'fn ir_run_optimization_pipeline' compiler/src/ir/ir.zn
grep -q 'ir_validate_function current' compiler/src/ir/ir.zn
grep -q 'ir_validate_function next' compiler/src/ir/ir.zn
grep -q 'ir_cfg_prune_unreachable next' compiler/src/ir/ir.zn
grep -q 'ir_validate_function cfg' compiler/src/ir/ir.zn
grep -q 'ir_mem2reg_single_block cfg' compiler/src/ir/ir.zn
grep -q 'ir_validate_function promoted' compiler/src/ir/ir.zn
grep -q 'ir_optimize_function_v2 promoted' compiler/src/ir/ir.zn
grep -q 'ir_validate_function cleaned' compiler/src/ir/ir.zn
grep -q 'ir_run_optimization_pipeline raw' compiler/src/ir/ir.zn
grep -q 'ir_index_record_count' compiler/src/ir/index.zn
grep -q 'ir_index_fill' compiler/src/ir/index.zn
grep -q 'fn ir_cfg_collect_reachable' compiler/src/ir/cfg.zn
grep -q 'fn ir_cfg_collect_edges' compiler/src/ir/cfg.zn
grep -q 'fn ir_cfg_has_edge' compiler/src/ir/cfg.zn
grep -q 'fn ir_cfg_validate_phi_edges' compiler/src/ir/cfg.zn
grep -q 'phi contains duplicate predecessor' compiler/src/ir/cfg.zn
grep -q 'phi predecessor is not a CFG edge' compiler/src/ir/cfg.zn
grep -q 'fn ir_cfg_validate_pruned' compiler/src/ir/cfg.zn
grep -q 'fn ir_cfg_prune_unreachable' compiler/src/ir/cfg.zn
grep -q 'fn ir_dom_compute' compiler/src/ir/dominators.zn
grep -q 'fn ir_dom_compute_idom' compiler/src/ir/dominator_tree.zn
grep -q 'fn ir_dom_build_tree' compiler/src/ir/dominator_tree.zn
grep -q 'fn ir_dom_compute_frontier' compiler/src/ir/dominator_tree.zn
grep -q 'fn ir_dom_frontier_contains' compiler/src/ir/dominator_tree.zn
grep -q 'fn ir_ud_collect_defs' compiler/src/ir/use_def.zn
grep -q 'fn ir_ud_collect_uses' compiler/src/ir/use_def.zn
grep -q 'fn ir_validate_ssa_dominance' compiler/src/ir/ssa_validate.zn
grep -q 'fn ir_ssa_validate_phi_value' compiler/src/ir/ssa_validate.zn
grep -q 'phi incoming value does not dominate predecessor edge' compiler/src/ir/ssa_validate.zn
grep -q 'phi uses undefined temporary value' compiler/src/ir/ssa_validate.zn
grep -q 'ir_validate_ssa_dominance code' compiler/src/ir/mem2reg.zn
grep -q 'ir_validate_ssa_dominance multi' compiler/src/ir/mem2reg.zn
grep -q 'ir_sccp_optimize multi' compiler/src/ir/mem2reg.zn
grep -q 'ir_sccp_optimize_edges sccp' compiler/src/ir/mem2reg.zn
grep -q 'ir_cfg_simplify edge_sccp' compiler/src/ir/mem2reg.zn
grep -q 'ir_cfg_prune_unreachable simplified' compiler/src/ir/mem2reg.zn
grep -q 'fn ir_mem2reg_single_block' compiler/src/ir/mem2reg.zn
grep -q 'fn ir_mem2reg_multi_block_plan' compiler/src/ir/mem2reg_ssa.zn
grep -q 'fn ir_m2r_ssa_place_phis' compiler/src/ir/mem2reg_ssa.zn
grep -q 'fn ir_m2r_ssa_has_backedge' compiler/src/ir/mem2reg_ssa.zn
grep -q 'fn ir_mem2reg_multi_block' compiler/src/ir/mem2reg_multi.zn
grep -q 'ir_mem2reg_loop code' compiler/src/ir/mem2reg_multi.zn
grep -q 'fn ir_mem2reg_loop' compiler/src/ir/mem2reg_loop.zn
grep -q 'fn ir_m2r_loop_assign_phi_temps' compiler/src/ir/mem2reg_loop.zn
grep -q 'fn ir_m2r_loop_emit_phis_for_block' compiler/src/ir/mem2reg_loop.zn
grep -q 'loop mem2reg phi predecessor has no current value' compiler/src/ir/mem2reg_loop.zn
grep -q 'fn ir_sccp_merge_state' compiler/src/ir/sccp.zn
grep -q 'fn ir_sccp_phi_state' compiler/src/ir/sccp.zn
grep -q 'fn ir_sccp_sweep' compiler/src/ir/sccp.zn
grep -q 'fn ir_sccp_optimize' compiler/src/ir/sccp.zn
grep -q 'fn ir_sccp_edge_phi_state' compiler/src/ir/sccp_edges.zn
grep -q 'ir_sccp_edge_live executable_edges, pred, block_label' compiler/src/ir/sccp_edges.zn
grep -q 'fn ir_sccp_optimize_edges' compiler/src/ir/sccp_edges.zn
grep -q 'fn ir_cfg_simplify_collect_phi_aliases' compiler/src/ir/cfg_simplify.zn
grep -q 'fn ir_cfg_simplify_branch_to_next' compiler/src/ir/cfg_simplify.zn
grep -q 'ir_cfg_thread_branches out' compiler/src/ir/cfg_simplify.zn
grep -q 'ir_cfg_merge_blocks threaded' compiler/src/ir/cfg_simplify.zn
grep -q 'ir_gvn_optimize merged' compiler/src/ir/cfg_simplify.zn
grep -q 'ir_licm_optimize gvn' compiler/src/ir/cfg_simplify.zn
grep -q 'fn ir_cfg_thread_branches' compiler/src/ir/cfg_merge.zn
grep -q 'fn ir_cfg_merge_blocks' compiler/src/ir/cfg_merge.zn
grep -q 'fn ir_gvn_candidate' compiler/src/ir/gvn.zn
grep -q 'fn ir_gvn_key' compiler/src/ir/gvn.zn
grep -q 'ir_dom_dominates dom, block_count, previous_block, block' compiler/src/ir/gvn.zn
grep -q 'fn ir_gvn_optimize' compiler/src/ir/gvn.zn
grep -q 'fn ir_licm_find_backedge' compiler/src/ir/licm.zn
grep -q 'ir_dom_dominates dom, block_count, header, tail' compiler/src/ir/licm.zn
grep -q 'fn ir_licm_build_loop' compiler/src/ir/licm.zn
grep -q 'fn ir_licm_find_preheader' compiler/src/ir/licm.zn
grep -q 'fn ir_licm_mark_invariants' compiler/src/ir/licm.zn
grep -q 'fn ir_licm_optimize' compiler/src/ir/licm.zn

echo 'Zinc IR validator + verified optimizer/CFG/mem2reg/SCCP/GVN/LICM pipeline: passed'
