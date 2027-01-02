CLANG ?= clang
BUILD := build
ZINC_SEED ?= bootstrap/seed/zinc-linux-x86_64
LLVM_RUNTIME := runtime/zinc_runtime.ll
BYTES_RUNTIME := runtime/zinc_bytes.ll
FS_RUNTIME := runtime/zinc_fs.ll
FS_POSIX_RUNTIME := runtime/zinc_fs_posix.ll
PATH_RUNTIME := runtime/zinc_path.ll
PROCESS_POSIX_RUNTIME := runtime/zinc_process_posix.ll
ZINC_BUILD := $(BUILD)/zinc-build
SELF_ZINCC := $(BUILD)/zincc
ZINC_DRIVER := $(BUILD)/zinc-driver
ZINC_SEED_TOOL := $(BUILD)/zinc-seed
COMPILER_STAMP := $(BUILD)/.compiler.stamp
COMPILER_OUTPUTS := $(COMPILER_STAMP) $(SELF_ZINCC) $(ZINC_DRIVER) $(BUILD)/zincc.verified $(BUILD)/.selfhost-verified
COMPILER_MANIFEST := compiler/sources.list
COMPILER_SOURCES := $(shell sed '/^[[:space:]]*\#/d; /^[[:space:]]*$$/d' $(COMPILER_MANIFEST))
RUNTIME_SOURCES := $(LLVM_RUNTIME) $(BYTES_RUNTIME) $(FS_RUNTIME) $(FS_POSIX_RUNTIME) $(PATH_RUNTIME) $(PROCESS_POSIX_RUNTIME)
CLANG_BIN := $(shell command -v $(firstword $(CLANG)))
# The compiler and driver are optimized at link time where clang can do that.
ZINC_HOST_FLAGS ?= $(shell echo 'int main(void){return 0;}' | $(CLANG) -flto -x c - -o /dev/null >/dev/null 2>&1 && echo -flto)
.PHONY: all compiler fast-compiler native-rebuild seed-export build-check build-dependency-check benchmark-check scg-benchmark driver-check package-check native-surfaces-check native-backend-elf-check native-llvm-differential-check semantic-check core-check editor-support-check backend-boundary-check ir-middle-end-check wasm-object-check wasi-check test clean

all: compiler

.PHONY: lsp-check
lsp-check:
	node --test tests/lsp.test.cjs

# Intentionally uses a supplied existing compiler; never starts a rebuild.
.PHONY: lsp-release-check
lsp-release-check:
	node tools/lsp_release_check.cjs

.PHONY: compiler-diagnostics-check
compiler-diagnostics-check: compiler
	ZINC_TEST_COMPILER=$(CURDIR)/build/zincc node --test tests/compiler_check.test.cjs tests/lsp.test.cjs

.PHONY: scg-preflight-check
scg-preflight-check: compiler
	bin/zinc tests/scg_capability.zn -o $(BUILD)/scg-capability
	$(BUILD)/scg-capability
	bin/zinc tests/scg_plan.zn -o $(BUILD)/scg-plan
	$(BUILD)/scg-plan
	sh tests/scg_preflight.sh
	sh tests/scg_deferred.sh
	sh tests/scg_object.sh
	sh tests/scg_object_batch.sh
	sh tests/scg_native_ir_object.sh
	sh tests/scg_native_call.sh
	sh tests/scg_native_branch.sh
	sh tests/scg_deep_calls.sh
	sh tests/scg_mixed.sh
	sh tests/scg_batch.sh
	sh tests/scg_cli.sh
	sh tests/scg_module.sh

.PHONY: network-check cli-package-check formatter fmt-package-check test-package-check

$(BUILD):
	mkdir -p $(BUILD)

$(ZINC_BUILD): Makefile tools/zinc_build.zn $(ZINC_SEED) $(CLANG_BIN) $(RUNTIME_SOURCES) | $(BUILD)
	chmod +x $(ZINC_SEED)
	$(ZINC_SEED) tools/zinc_build.zn $(BUILD)/zinc-build.ll
	$(CLANG) -Wno-override-module -O2 \
		$(BUILD)/zinc-build.ll \
		$(LLVM_RUNTIME) \
		$(BYTES_RUNTIME) \
		$(FS_RUNTIME) \
		$(FS_POSIX_RUNTIME) \
		$(PATH_RUNTIME) \
		$(PROCESS_POSIX_RUNTIME) \
		-o $(ZINC_BUILD)

# One builder invocation owns all of these outputs, including with make -j.
$(COMPILER_OUTPUTS) &: Makefile $(ZINC_BUILD) $(COMPILER_MANIFEST) $(COMPILER_SOURCES) tools/zinc_driver.zn $(ZINC_SEED) $(RUNTIME_SOURCES) $(CLANG_BIN)
	ZINC_SEED=$(ZINC_SEED) CLANG=$(CLANG) ZINC_HOST_FLAGS='$(ZINC_HOST_FLAGS)' $(ZINC_BUILD)
	chmod +x bin/zinc bin/zincc $(SELF_ZINCC) $(ZINC_DRIVER) $(ZINC_BUILD)
	@touch $(COMPILER_STAMP)

$(ZINC_SEED_TOOL): tools/zinc_seed.zn $(SELF_ZINCC) $(ZINC_DRIVER)
	$(ZINC_DRIVER) tools/zinc_seed.zn -o $(ZINC_SEED_TOOL).next
	chmod +x $(ZINC_SEED_TOOL).next
	mv $(ZINC_SEED_TOOL).next $(ZINC_SEED_TOOL)

compiler: $(COMPILER_OUTPUTS) $(ZINC_SEED_TOOL) $(BUILD)/zinc-core.o
	@echo 'Self-hosted Zinc compiler: $(SELF_ZINCC)'
	@echo 'Zinc-native driver: $(ZINC_DRIVER)'
	@echo 'Zinc-native build orchestrator: $(ZINC_BUILD)'

# Faster edit/compile loop after one successful bootstrap. The current compiler
# acts as the seed, while stage2 == stage3 == stage4 is still verified.
fast-compiler: $(ZINC_BUILD)
	@if [ ! -x "$(SELF_ZINCC)" ]; then echo 'fast-compiler requires an existing build/zincc; run make compiler once first' >&2; exit 1; fi
	@echo 'Fast self-host rebuild using $(SELF_ZINCC) as the seed'
	ZINC_SEED=$(SELF_ZINCC) CLANG=$(CLANG) ZINC_HOST_FLAGS='$(ZINC_HOST_FLAGS)' $(ZINC_BUILD)
	$(ZINC_DRIVER) tools/zinc_seed.zn -o $(ZINC_SEED_TOOL).next
	chmod +x bin/zinc bin/zincc $(SELF_ZINCC) $(ZINC_DRIVER) $(ZINC_BUILD) $(ZINC_SEED_TOOL).next
	mv $(ZINC_SEED_TOOL).next $(ZINC_SEED_TOOL)
	@touch $(COMPILER_STAMP)

# Prepare objects once. Native stage rebuilds never compile C implicitly.
ZINC_CC ?= gcc
.PHONY: native-runtime native-network-runtime native-selfhost-ld
native-runtime: $(BUILD)/zinc-native.o
native-network-runtime: native-runtime $(BUILD)/zinc-net.o

ZINC_RUNTIME_COMPILER ?= $(SELF_ZINCC)
$(BUILD)/zinc-core.o: runtime/core.zn $(ZINC_RUNTIME_COMPILER) | $(BUILD)
	ZINC_BACKEND=native-runtime $(ZINC_RUNTIME_COMPILER) $< $@.next
	mv $@.next $@

# Keep the native-ld filename compatible with existing compilers.
$(BUILD)/zinc-native.o: $(BUILD)/zinc-core.o
	cp $< $@.next
	mv $@.next $@

$(BUILD)/zinc-net.o: runtime/zinc_net.c | $(BUILD)
	$(ZINC_CC) -O2 -pthread -c $< -o $@.next
	mv $@.next $@

.PHONY: native-windows-check
native-windows-check: compiler
	sh tests/native_windows.sh

.PHONY: native-selfhost-windows
native-selfhost-windows:
	sh tools/native_selfhost_windows.sh

.PHONY: native-shared-runtime native-selfhost-dynamic
native-shared-runtime: $(BUILD)/libzinc-native.so

$(BUILD)/libzinc-native.so: runtime/core.zn $(ZINC_RUNTIME_COMPILER) | $(BUILD)
	ZINC_BACKEND=native-runtime-shared $(ZINC_RUNTIME_COMPILER) $< $@.next
	@# Older seeds silently emit LLVM IR for unknown backends.
	@test "$$(od -An -tx1 -N4 $@.next | tr -d ' ')" = 7f454c46 || { echo 'Compiler lacks native-runtime-shared support' >&2; rm -f $@.next; exit 1; }
	mv $@.next $@

native-selfhost-dynamic:
	sh tools/native_selfhost.sh native-dynamic

native-selfhost-ld:
	sh tools/native_selfhost.sh native-ld

.PHONY: native-selfhost native-cc-check
native-selfhost:
	sh tools/native_selfhost.sh

native-cc-check: compiler
	sh tests/native_cc.sh

native-rebuild: compiler
	ZINC_SEED=$(SELF_ZINCC) CLANG=$(CLANG) ZINC_HOST_FLAGS='$(ZINC_HOST_FLAGS)' $(ZINC_BUILD)
	$(ZINC_DRIVER) tools/zinc_seed.zn -o $(ZINC_SEED_TOOL).next
	chmod +x $(ZINC_SEED_TOOL).next
	mv $(ZINC_SEED_TOOL).next $(ZINC_SEED_TOOL)
	@touch $(COMPILER_STAMP)

seed-export: native-rebuild
	$(ZINC_SEED_TOOL)

build-check: compiler
	sh tests/bootstrap_build.sh
	sh tests/build_dependencies.sh

build-dependency-check:
	sh tests/build_dependencies.sh

benchmark-check: compiler
	sh tests/benchmark_runner.sh

scg-benchmark: compiler
	python3 tools/scg_benchmark.py --zincc $(SELF_ZINCC) --clang $(CLANG)

formatter: compiler
	bin/zinc install packages/zinc-fmt >/dev/null
	bin/zinc build packages/zinc-fmt -o $(BUILD)/zinc-fmt

fmt-package-check: formatter
	sh tests/fmt_package.sh

test-package-check: compiler
	sh tests/test_package.sh

cli-package-check: compiler
	sh tests/cli_package.sh

network-check: compiler
	sh tests/net_package.sh

driver-check: compiler
	bin/zinc tests/selfhost_memory.zn -o $(BUILD)/driver-memory
	$(BUILD)/driver-memory
	bin/zinc tests/selfhost_structs.zn -o $(BUILD)/driver-structs
	$(BUILD)/driver-structs
	bin/zinc tests/selfhost_arrays.zn -o $(BUILD)/driver-arrays
	$(BUILD)/driver-arrays
	bin/zinc tests/selfhost_operators.zn -o $(BUILD)/driver-operators
	$(BUILD)/driver-operators
	@echo 'Zinc-native driver + memory + struct + array + operator parity: passed'

package-check: compiler
	sh tests/package_check.sh
	sh tests/package_git_shared.sh

native-surfaces-check: compiler
	bin/zinc tools/native_surfaces_runner.zn -o $(BUILD)/native-surfaces-runner
	$(BUILD)/native-surfaces-runner

native-backend-elf-check: compiler
	BUILD=$(BUILD)/native-backend ZINCC=bin/zincc CLANG=$(CLANG) sh tests/native_backend_elf.sh
	sh tests/native_cli.sh

native-llvm-differential-check: compiler
	BUILD=$(BUILD)/native-llvm-differential ZINCC=bin/zincc CLANG=$(CLANG) sh tests/native_llvm_differential.sh

semantic-check: compiler
	sh tests/semantic_errors.sh

.PHONY: doom-check
doom-check: compiler
	sh tests/doom.sh

core-check: compiler
	sh tests/core_language.sh

.PHONY: borrow-check
borrow-check: compiler
	sh tests/borrow_check.sh

editor-support-check: compiler
	sh tests/editor_support.sh

backend-boundary-check:
	sh tests/backend_boundary.sh

ir-middle-end-check: compiler
	BUILD=$(BUILD)/ir-middle-end ZINCC=bin/zincc CLANG=$(CLANG) LLVM_RUNTIME=$(LLVM_RUNTIME) sh tests/ir_middle_end.sh

wasm-object-check: compiler
	CLANG=$(CLANG) sh tests/wasm_object.sh

# Prebuilt runtime module for the Zinc WebAssembly backend (needs a WASI SDK once, at build time).
wasm-runtime: build/zinc-runtime.wasm
build/zinc-runtime.wasm: runtime/zinc_wasi.c runtime/zinc_wasm_glue.c tools/wasm/build-runtime.sh
	WASI_SDK_PATH="$(WASI_SDK_PATH)" sh tools/wasm/build-runtime.sh $@

# LLVM-free backend: compile every test program to wasm and compare with the LLVM build.
wasm-backend-check: compiler build/zinc-runtime.wasm
	sh tests/wasm_backend.sh

# The compiler compiled to wasm by its own backend has to reproduce itself.
.PHONY: wasm-selfhost-check
wasm-selfhost-check: compiler build/zinc-runtime.wasm
	sh tests/wasm_selfhost.sh

wasi-check: compiler
	WASI_SDK_PATH="$(WASI_SDK_PATH)" sh tests/wasi.sh

test: compiler editor-support-check
	sh tests/bootstrap_build.sh
	sh tests/build_dependencies.sh
	sh tests/runtime_cache.sh
	sh tests/index_precedence.sh
	sh tests/benchmark_runner.sh
	sh tests/backend_boundary.sh
	BUILD=$(BUILD)/native-backend ZINCC=bin/zincc CLANG=$(CLANG) sh tests/native_backend_elf.sh
	sh tests/native_cli.sh
	BUILD=$(BUILD)/ir-middle-end ZINCC=bin/zincc CLANG=$(CLANG) LLVM_RUNTIME=$(LLVM_RUNTIME) sh tests/ir_middle_end.sh
	BUILD=$(BUILD)/native-llvm-differential ZINCC=bin/zincc CLANG=$(CLANG) sh tests/native_llvm_differential.sh
	bin/zinc tests/selfhost_memory.zn -o $(BUILD)/driver-memory
	$(BUILD)/driver-memory
	bin/zinc tests/selfhost_structs.zn -o $(BUILD)/driver-structs
	$(BUILD)/driver-structs
	bin/zinc tests/selfhost_arrays.zn -o $(BUILD)/driver-arrays
	$(BUILD)/driver-arrays
	bin/zinc tests/selfhost_operators.zn -o $(BUILD)/driver-operators
	$(BUILD)/driver-operators
	@echo 'Zinc-native driver + memory + struct + array + operator parity: passed'
	bin/zinc tools/native_surfaces_runner.zn -o $(BUILD)/native-surfaces-runner
	$(BUILD)/native-surfaces-runner
	sh tests/scg_module.sh
	sh tests/semantic_errors.sh
	sh tests/core_language.sh
	sh tests/borrow_check.sh
	sh tests/package_check.sh
	sh tests/package_git_shared.sh
	sh tests/bundled_packages.sh

clean:
	rm -rf $(BUILD)
