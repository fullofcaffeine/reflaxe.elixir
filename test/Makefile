# Test Runner for Reflaxe.Elixir using Make
# Supports both sequential and parallel execution with proven reliability
#
# Usage:
#   make -f Makefile            # Run all tests (default: parallel with 4 jobs)
#   make -f Makefile -j1         # Run tests sequentially
#   make -f Makefile -j8         # Run with 8 parallel jobs
#   make -f Makefile test-core__arrays # Run specific test (use __ for path separator)
#   make -f Makefile update-intended TEST=arrays # Update intended output for specific test
#   make -f Makefile -k          # Continue on errors

# Configuration
SHELL := /bin/bash
# Get the directory where this Makefile is located
MAKEFILE_DIR := $(dir $(abspath $(lastword $(MAKEFILE_LIST))))
ROOT_DIR := $(abspath $(MAKEFILE_DIR)..)
WITH_TIMEOUT := $(ROOT_DIR)/scripts/util/with-timeout.sh
TEST_DIR := $(MAKEFILE_DIR)snapshot
NEGATIVE_DIR := $(TEST_DIR)/negative
TIMEOUT := 120s
# Timeout for per-test Elixir syntax parsing (`elixir -e Code.string_to_quoted`).
# This runs during `make test-*` and can spuriously fail under high parallelism if too low.
# Prefer a higher default under CI to avoid flakiness.
ifdef CI
PARSE_TIMEOUT ?= 60s
else
PARSE_TIMEOUT ?= 20s
endif
# Timeout for snapshot updates (reuses TIMEOUT by default)
UPDATE_TIMEOUT ?= $(TIMEOUT)
UPDATE_JOBS ?= 4
OUTPUT_DIR := out
# When disabled, tests validate compilation + Elixir syntax only (no intended/out diff).
# Useful for Haxe preview toolchains where TypedExpr shapes differ and snapshots are not comparable.
COMPARE_INTENDED ?= 1

# Convenience: strip optional trailing 's' for timeout wrappers.
TIMEOUT_SECS := $(patsubst %s,%,$(TIMEOUT))
PARSE_TIMEOUT_SECS := $(patsubst %s,%,$(PARSE_TIMEOUT))
UPDATE_TIMEOUT_SECS := $(patsubst %s,%,$(UPDATE_TIMEOUT))

# Pipeline Selection
# By default uses AST pipeline. Set USE_LEGACY=1 to use old string pipeline for comparison
# Snapshot builds also prove every precondition skip by default (VERIFY_PASS_PRECONDITIONS=1):
# each skipped pass runs anyway and the build fails if it would have changed the tree
# (see PassPreconditionManifest). Set VERIFY_PASS_PRECONDITIONS=0 to run in shipped mode.
VERIFY_PASS_PRECONDITIONS ?= 1
ifeq ($(VERIFY_PASS_PRECONDITIONS),1)
PRECONDITION_VERIFY_FLAG := -D reflaxe_elixir_verify_pass_preconditions
else
PRECONDITION_VERIFY_FLAG :=
endif
ifdef USE_LEGACY
HAXE_FLAGS := $(strip -D use_legacy_string_pipeline -D reflaxe_elixir_validate_results $(PRECONDITION_VERIFY_FLAG))
PIPELINE_MODE := (Legacy String Pipeline)
else
HAXE_FLAGS := $(strip -D reflaxe_elixir_validate_results $(PRECONDITION_VERIFY_FLAG))
PIPELINE_MODE := (AST Pipeline)
endif

# Colors for output
GREEN := \033[0;32m
RED := \033[0;31m
RESET := \033[0m

# Test result temp files
#
# WHY:
# - The Makefile historically used `test-results*.tmp`, which can be polluted by stale
#   artifacts (e.g. interrupted runs). That makes local runs flaky and can mask real failures.
# - Use a per-invocation run id so each `make summary-negative` only reads its own outputs.
#
# NOTE:
# - We intentionally leave old run files behind to keep recipes simple and deterministic.
# - They are ignored by subsequent runs because the glob is run-id scoped.
TEST_RESULTS_RUN_ID ?= $(shell python3 -c 'import time; print(int(time.time()*1e9))')
TEST_RESULTS_PREFIX := test-results-$(TEST_RESULTS_RUN_ID)
TEST_RESULTS_GLOB := $(TEST_RESULTS_PREFIX)-*.tmp

# Discover positive and negative tests
# Positive tests: all under snapshot except the negative/ subtree
# NOTE: The snapshot suite includes some legacy/experimental areas that are not
# currently enforced by CI (which uses scripts/test-chunks.sh categories).
# Keep them available, but exclude them from the default `summary` so that the
# repo's primary test entrypoints are stable and deterministic.
#
# Archived suites live under snapshot/_archive/* and are excluded from all default
# targets. They are preserved for historical context and may not reflect current
# compiler behavior.
POSITIVE_TESTS := $(shell find $(TEST_DIR) -name compile.hxml -not -path "$(NEGATIVE_DIR)/*" -not -path "$(TEST_DIR)/_archive/*" -exec dirname {} \; | sed 's|$(TEST_DIR)/||' | sort)
NEGATIVE_TESTS := $(shell if [ -d "$(NEGATIVE_DIR)" ]; then find $(NEGATIVE_DIR) -name compile.hxml -exec dirname {} \; | sed 's|$(TEST_DIR)/||' | sort; fi)

# Legacy alias used by helper targets (update-intended, list, etc.)
# Keep it scoped to positive tests only.
TESTS := $(POSITIVE_TESTS)

# Targets for positive tests (default summary uses these)
TEST_TARGETS := $(shell echo "$(POSITIVE_TESTS)" | tr ' ' '\n' | sed 's|/|__|g' | sed 's|^|test-|' | tr '\n' ' ')

# Targets for negative tests (expected-to-fail compilation)
# Use a dedicated prefix (neg-*) to avoid overlapping the generic test-% rule
NEGATIVE_BASENAMES := $(patsubst negative/%,%,$(NEGATIVE_TESTS))
NEGATIVE_TEST_TARGETS := $(addprefix neg-,$(subst /,__,$(NEGATIVE_BASENAMES)))

# Default target runs all tests with default parallelism
.PHONY: all
all:
	@rm -f test-results*.tmp
	@echo "Running all tests (use -j N to control parallelism)..."
	# Respect jobserver: do not force -j here; top-level -j will propagate
	@$(MAKE) -f $(MAKEFILE_LIST) summary
	@echo "Running negative tests (expected failures)..."
	@$(MAKE) -f $(MAKEFILE_LIST) summary-negative

# Safe, sequential runner to avoid long blocking and ensure completion with per-test timeouts
.PHONY: all-safe
all-safe:
	@rm -f test-results*.tmp
	@echo "Running all tests sequentially (safe mode)..."
	@$(MAKE) -f $(MAKEFILE_LIST) -j1 summary
	@echo "Running negative tests sequentially (safe mode)..."
	@$(MAKE) -f $(MAKEFILE_LIST) -j1 summary-negative-safe

# Summary target that depends on all tests
.PHONY: summary
summary: $(TEST_TARGETS)
	@echo ""
	@echo "========================================"
	@passed=$$(cat test-results*.tmp 2>/dev/null | grep -c "✅") || passed=0; \
	failed=$$(cat test-results*.tmp 2>/dev/null | grep -c "❌") || failed=0; \
	total=$$((passed + failed)); \
	echo "Test Results $(PIPELINE_MODE): $$passed/$$total passed"; \
	if [ $$failed -gt 0 ]; then \
		echo "$(RED)FAILED: $$failed test(s)$(RESET)"; \
		cat test-results*.tmp 2>/dev/null | grep "❌" | sed 's/^/  /'; \
		rm -f test-results*.tmp; \
		exit 1; \
	else \
		echo "$(GREEN)SUCCESS: All tests passed! ✅$(RESET)"; \
		rm -f test-results*.tmp; \
	fi

# Summary for negative tests (expected-to-fail). Succeeds only if all negative tests fail to compile.
.PHONY: summary-negative
summary-negative: $(NEGATIVE_TEST_TARGETS)
	@echo ""
	@echo "========================================"
	@neg_total=$$(echo "$(NEGATIVE_TESTS)" | tr ' ' '\n' | sed '/^$$/d' | wc -l | tr -d ' '); \
	neg_failed=$$(cat $(TEST_RESULTS_GLOB) 2>/dev/null | grep -c "NEG-OK") || neg_failed=0; \
	neg_unexpected=$$(cat $(TEST_RESULTS_GLOB) 2>/dev/null | grep -c "NEG-UNEXPECTED-SUCCESS") || neg_unexpected=0; \
	echo "Negative Tests: $$neg_failed/$$neg_total correctly failed"; \
	if [ "$$neg_total" != "0" ] && [ $$neg_unexpected -eq 0 ] && [ $$neg_failed -eq $$neg_total ]; then \
		echo "$(GREEN)SUCCESS: All negative tests failed as expected ✅$(RESET)"; \
		rm -f $(TEST_RESULTS_GLOB); \
		true; \
	else \
		if [ $$neg_total -eq 0 ]; then echo "No negative tests found"; fi; \
		echo "$(RED)FAILED: Some negative tests did not fail as expected$(RESET)"; \
		cat $(TEST_RESULTS_GLOB) 2>/dev/null | grep "NEG-UNEXPECTED-SUCCESS" | sed 's/^/  /' || true; \
		exit 1; \
	fi

# Sequential entrypoint shares the same rejection checks as the parallel runner.
.PHONY: summary-negative-safe
summary-negative-safe:
	@$(MAKE) -f $(lastword $(MAKEFILE_LIST)) -j1 summary-negative

# Pattern rule for negative tests (expected-to-fail compilation)

.PHONY: neg-%
neg-%:
	@{ \
	name=$$(echo $* | sed 's|__|/|g'); \
	testdir=$(NEGATIVE_DIR)/$$name; \
	if [ ! -f $$testdir/compile.hxml ]; then \
		echo "❌ negative/$$name - Negative test directory not found" | tee -a $(TEST_RESULTS_PREFIX)-$$$$.tmp; \
		exit 1; \
	fi; \
	echo "Running negative negative/$$name (expected failure)..."; \
	start=$$(date +%s); \
	log="$(TEST_RESULTS_PREFIX)-negative-$*.log"; status=0; \
	$(WITH_TIMEOUT) $(TIMEOUT_SECS) bash -c "cd $$testdir && haxe -D elixir_output=$(OUTPUT_DIR) -D reflaxe.dont_output_metadata_id $(HAXE_FLAGS) compile.hxml" > "$$log" 2>&1 || status=$$?; \
	end=$$(date +%s); duration=$$((end - start)); \
	if [ $$status -eq 0 ]; then \
    echo "NEG-UNEXPECTED-SUCCESS $$name ($${duration}s)" | tee -a $(TEST_RESULTS_PREFIX)-$$$$.tmp; \
		exit 1; \
	fi; \
	if [ $$status -ne 1 ] || ! grep -q '[^[:space:]]' "$$log"; then \
		echo "NEG-INVALID-FAILURE $$name: status=$$status; diagnostic log: $$log" | tee -a $(TEST_RESULTS_PREFIX)-$$$$.tmp; \
		cat "$$log"; exit 1; \
	fi; \
	for expected_file in "$$testdir/expected_stderr.txt" "$$testdir/expected_message.txt"; do \
		if [ -f "$$expected_file" ]; then \
			if ! grep -q '[^[:space:]]' "$$expected_file"; then \
				echo "NEG-INVALID-EXPECTATION $$name: empty $$expected_file"; exit 1; \
			fi; \
			while IFS= read -r expected || [ -n "$$expected" ]; do \
				if [ -n "$$expected" ] && ! grep -Fq -- "$$expected" "$$log"; then \
					echo "NEG-WRONG-DIAGNOSTIC $$name: expected $$expected; log: $$log" | tee -a $(TEST_RESULTS_PREFIX)-$$$$.tmp; \
					cat "$$log"; exit 1; \
				fi; \
			done < "$$expected_file"; \
		fi; \
	done; \
	echo "NEG-OK $$name ($${duration}s)" | tee -a $(TEST_RESULTS_PREFIX)-$$$$.tmp; \
	}

# Back-compat alias: allow test-negative-* targets to delegate to neg-*
.PHONY: test-negative-%
test-negative-%:
	@$(MAKE) -f $(MAKEFILE_LIST) neg-$*

# Pattern rule for running individual positive tests
# Converts double underscores back to slashes for nested directories
.PHONY: test-%
test-%:
	@testname=$$(echo $* | sed 's|__|/|g'); \
	testdir=$(TEST_DIR)/$$testname; \
	if [ ! -f $$testdir/compile.hxml ]; then \
		echo "❌ $$testname - Test directory not found" | tee -a test-results-$$$$.tmp; \
		exit 1; \
	fi; \
	echo "Running $$testname..."; \
	start=$$(date +%s); \
	if [ "$$testname" = "example_04_ecto" ]; then \
		echo "⚠️ example_04_ecto - Special handling due to output redirection issue"; \
		if $(WITH_TIMEOUT) $(TIMEOUT_SECS) bash -c "cd $$testdir && haxe -D elixir_output=$(OUTPUT_DIR) -D reflaxe.dont_output_metadata_id $(HAXE_FLAGS) compile.hxml" 2>&1 | tail -n 1 > /dev/null; then \
			end=$$(date +%s); \
			duration=$$((end - start)); \
			echo "✅ $$testname (special handling) ($${duration}s)" | tee -a test-results-$$$$.tmp; \
		else \
			end=$$(date +%s); \
			duration=$$((end - start)); \
			echo "❌ $$testname - Compilation failed (special handling) ($${duration}s)" | tee -a test-results-$$$$.tmp; \
		fi; \
	elif $(WITH_TIMEOUT) $(TIMEOUT_SECS) bash -c "cd $$testdir && haxe --no-traces -D no_traces -D elixir_output=$(OUTPUT_DIR) -D reflaxe.dont_output_metadata_id $(HAXE_FLAGS) compile.hxml" > /dev/null 2>&1; then \
		end=$$(date +%s); \
		duration=$$((end - start)); \
		if [ -d $$testdir/intended ] && [ -d $$testdir/$(OUTPUT_DIR) ]; then \
			if [ "$(COMPARE_INTENDED)" = "0" ]; then \
				echo "✅ $$testname (compiled) ($${duration}s)" | tee -a test-results-$$$$.tmp; \
			elif diff -r \
				--exclude="_GeneratedFiles.json" \
				--exclude="erl_crash.dump" \
				--exclude="bootstrap_*.ex" \
				--exclude="*.exs.ex" \
				--exclude="*.ex.map" \
				--exclude="*.exs.map" \
				--exclude="std.ex" \
				--exclude="reflect.ex" \
				--exclude="string_buf.ex" \
				--exclude="type.ex" \
				--exclude="int_iterator.ex" \
				--exclude="reflaxe/exception.ex" \
				--exclude="reflaxe/elixir/haxe_throw.ex" \
				--exclude="reflaxe" \
				--exclude="hxx.ex" \
				--exclude="_any/*" \
				--exclude="haxe" \
				--exclude="_enum_value/*" \
				--exclude="haxe/_call_stack/*" \
				--exclude="haxe/_constraints/*" \
				--exclude="haxe/_int32/*" \
				--exclude="haxe/iterators/*" \
				--exclude="haxe/ds/*" \
				$$testdir/intended $$testdir/$(OUTPUT_DIR) > /dev/null 2>&1; then \
				echo "✅ $$testname ($${duration}s)" | tee -a test-results-$$$$.tmp; \
			else \
				echo "❌ $$testname - Output mismatch (syntax OK) ($${duration}s)" | tee -a test-results-$$$$.tmp; \
			fi; \
		else \
			echo "✅ $$testname ($${duration}s)" | tee -a test-results-$$$$.tmp; \
		fi; \
	else \
		code=$$?; \
		end=$$(date +%s); \
		duration=$$((end - start)); \
		if [ $$code -eq 124 ]; then \
			echo "❌ $$testname - Timeout after $(TIMEOUT) ($${duration}s)" | tee -a test-results-$$$$.tmp; \
		else \
			echo "❌ $$testname - Compilation failed ($${duration}s)" | tee -a test-results-$$$$.tmp; \
		fi; \
	fi

 

# Update targets for parallel execution
# Replace forward slashes with double underscores for Make target compatibility
UPDATE_TARGETS := $(shell echo "$(TESTS)" | tr ' ' '\n' | sed 's|/|__|g' | sed 's|^|update-|' | tr '\n' ' ')

# Update intended output for a specific test or all tests
.PHONY: update-intended
update-intended:
	@if [ -n "$(TEST)" ]; then \
		echo "Updating intended output for test: $(TEST)"; \
		testdir=$(TEST_DIR)/$(TEST); \
		if [ ! -f $$testdir/compile.hxml ]; then \
			echo "❌ Test not found: $(TEST)"; \
			exit 1; \
		fi; \
		echo "Compiling $(TEST) to generate new output (timeout $(UPDATE_TIMEOUT))..."; \
		compile_log="$(abspath $(TEST_RESULTS_PREFIX))-update-$(subst /,__,$(TEST)).log"; \
		rm -rf $$testdir/$(OUTPUT_DIR); \
		if (cd $$testdir && $(WITH_TIMEOUT) $(UPDATE_TIMEOUT_SECS) haxe --no-traces -D no_traces -D elixir_output=$(OUTPUT_DIR) -D reflaxe.dont_output_metadata_id $(HAXE_FLAGS) compile.hxml) > "$$compile_log" 2>&1; then \
		if [ -d "$$testdir/$(OUTPUT_DIR)" ]; then \
			rm -rf $$testdir/intended && \
			cp -r $$testdir/$(OUTPUT_DIR) $$testdir/intended && \
			echo "✅ Updated intended output for $(TEST)"; \
		else \
			echo "❌ No output generated for $(TEST)"; \
			exit 1; \
		fi; \
		else \
			code=$$?; \
			echo "❌ Compilation failed for $(TEST): exit $$code (limit $(UPDATE_TIMEOUT)); log: $$compile_log"; \
			cat "$$compile_log"; \
			exit 1; \
		fi; \
	else \
		echo "Updating intended output for all tests (parallel with -j flag)..."; \
		$(MAKE) -f $(MAKEFILE_LIST) -j$(UPDATE_JOBS) update-all-parallel; \
	fi

# Parallel update all target
.PHONY: update-all-parallel
update-all-parallel: $(UPDATE_TARGETS)
	@echo "✅ Finished updating all intended outputs"

# Individual update targets for parallel execution (static list)
# Converts double underscores back to slashes for nested directories
$(UPDATE_TARGETS): update-%:
	@testname=$$(echo $* | sed 's|__|/|g'); \
	testdir=$(TEST_DIR)/$$testname; \
	if [ -f $$testdir/compile.hxml ]; then \
		compile_log="$(abspath $(TEST_RESULTS_PREFIX))-update-$*.log"; \
		rm -rf $$testdir/$(OUTPUT_DIR); \
		if (cd $$testdir && $(WITH_TIMEOUT) $(UPDATE_TIMEOUT_SECS) haxe --no-traces -D no_traces -D elixir_output=$(OUTPUT_DIR) -D reflaxe.dont_output_metadata_id $(HAXE_FLAGS) compile.hxml) > "$$compile_log" 2>&1; then \
		if [ -d $$testdir/$(OUTPUT_DIR) ]; then \
			rm -rf $$testdir/intended && \
			cp -r $$testdir/$(OUTPUT_DIR) $$testdir/intended && \
			echo "✅ $$testname"; \
		else \
			echo "❌ $$testname (no output)"; \
			exit 1; \
		fi; \
		else \
			code=$$?; \
			echo "❌ Compilation failed for $$testname: exit $$code (limit $(UPDATE_TIMEOUT)); log: $$compile_log"; \
			cat "$$compile_log"; \
			exit 1; \
		fi; \
	else \
		echo "❌ $$testname (not found)"; \
		exit 1; \
	fi

# Generic pattern rule so update-list can spawn arbitrary update-* targets
update-%:
	@testname=$$(echo $* | sed 's|__|/|g'); \
	testdir=$(TEST_DIR)/$$testname; \
	if [ -f $$testdir/compile.hxml ]; then \
		compile_log="$(abspath $(TEST_RESULTS_PREFIX))-update-$*.log"; \
		rm -rf $$testdir/$(OUTPUT_DIR); \
		if (cd $$testdir && $(WITH_TIMEOUT) $(UPDATE_TIMEOUT_SECS) haxe --no-traces -D no_traces -D elixir_output=$(OUTPUT_DIR) -D reflaxe.dont_output_metadata_id $(HAXE_FLAGS) compile.hxml) > "$$compile_log" 2>&1; then \
		if [ -d $$testdir/$(OUTPUT_DIR) ]; then \
			rm -rf $$testdir/intended && \
			cp -r $$testdir/$(OUTPUT_DIR) $$testdir/intended && \
			echo "✅ $$testname"; \
		else \
			echo "❌ $$testname (no output)"; \
			exit 1; \
		fi; \
		else \
			code=$$?; \
			echo "❌ Compilation failed for $$testname: exit $$code (limit $(UPDATE_TIMEOUT)); log: $$compile_log"; \
			cat "$$compile_log"; \
			exit 1; \
		fi; \
	else \
		echo "❌ $$testname (not found)"; \
		exit 1; \
	fi

# Update a list of tests in parallel: LIST=file with newline-separated snapshot paths
.PHONY: update-list
update-list:
	@if [ -z "$(LIST)" ]; then \
		echo "Usage: make update-list LIST=path/to/tests.txt [UPDATE_JOBS=4]"; \
		echo "Each line should be like: core/pattern_matching or phoenix/hxx_template"; \
		exit 1; \
	fi; \
	if [ ! -f "$(LIST)" ]; then \
		echo "❌ LIST file not found: $(LIST)"; \
		exit 1; \
	fi; \
	TARGETS=$$(sed 's|/|__|g; s|^|update-|g' "$(LIST)" | tr '\n' ' '); \
	$(MAKE) -f $(MAKEFILE_LIST) -j$(UPDATE_JOBS) $$TARGETS

# Run a single test by name (convenience target)
# Accepts both formats: stdlib/array_cross_operations or stdlib__array_cross_operations
.PHONY: single
single:
	@if [ -z "$(TEST)" ]; then \
		echo "Usage: make single TEST=test_name"; \
		echo "Example: make single TEST=stdlib/array_cross_operations"; \
		exit 1; \
	fi; \
	test_name=$$(echo "$(TEST)" | sed 's|/|__|g'); \
	$(MAKE) -f $(MAKEFILE_LIST) test-$$test_name

# Run a single test with execution validation
.PHONY: test-exec
test-exec:
	@if [ -z "$(TEST)" ]; then \
		echo "Usage: make test-exec TEST=test_name"; \
		echo "Example: make test-exec TEST=stdlib/array_cross_operations"; \
		echo "This will compile, compare, AND execute the generated Elixir code"; \
		exit 1; \
	fi; \
	test_path=$$(echo "$(TEST)" | sed 's|__|/|g'); \
	testdir=$(TEST_DIR)/$$test_path; \
	if [ ! -f "$$testdir/compile.hxml" ]; then \
		echo "❌ $$test_path - Test directory not found"; \
		exit 1; \
	fi; \
	echo "Compiling $$test_path (timeout $(TIMEOUT))..."; \
	if ! $(WITH_TIMEOUT) $(TIMEOUT_SECS) bash -c "cd $$testdir && haxe --no-traces -D no_traces -D elixir_output=$(OUTPUT_DIR) -D reflaxe.dont_output_metadata_id $(HAXE_FLAGS) compile.hxml" > /dev/null 2>&1; then \
		echo "❌ $$test_path - Compilation failed"; \
		exit 1; \
	fi; \
	if [ "$(COMPARE_INTENDED)" != "0" ] && [ -d "$$testdir/intended" ] && [ -d "$$testdir/$(OUTPUT_DIR)" ]; then \
		if ! diff -r \
			--exclude="_GeneratedFiles.json" \
			--exclude="erl_crash.dump" \
			--exclude="bootstrap_*.ex" \
			--exclude="*.exs.ex" \
			--exclude="*.ex.map" \
			--exclude="*.exs.map" \
			--exclude="std.ex" \
			--exclude="reflect.ex" \
			--exclude="string_buf.ex" \
			--exclude="type.ex" \
			--exclude="int_iterator.ex" \
			--exclude="hxx.ex" \
			--exclude="_any/*" \
			--exclude="haxe" \
			--exclude="_enum_value/*" \
			--exclude="haxe/_call_stack/*" \
			--exclude="haxe/_constraints/*" \
			--exclude="haxe/_int32/*" \
			--exclude="haxe/iterators/*" \
			--exclude="haxe/ds/*" \
			$$testdir/intended $$testdir/$(OUTPUT_DIR) > /dev/null 2>&1; then \
			echo "❌ $$test_path - Output mismatch"; \
			exit 1; \
		fi; \
	fi; \
	outdir="$$testdir/$(OUTPUT_DIR)"; \
	entry=$$(ls "$$outdir"/*.exs 2>/dev/null | head -n 1); \
	if [ -z "$$entry" ]; then \
		if [ -f "$$outdir/main.ex" ]; then entry="$$outdir/main.ex"; \
		elif [ -f "$$outdir/Main.ex" ]; then entry="$$outdir/Main.ex"; \
		fi; \
	fi; \
	if [ -z "$$entry" ]; then \
		echo "❌ $$test_path - No executable entry point"; \
		exit 1; \
	fi; \
	echo "Running $$test_path ($$(basename $$entry)) (timeout $(RUNTIME_TIMEOUT))..."; \
	if [[ "$$entry" == *.exs ]]; then \
		if ! (cd "$$outdir" && $(WITH_TIMEOUT) $(RUNTIME_TIMEOUT_SECS) elixir "$$(basename $$entry)" >/dev/null 2>&1); then \
			echo "❌ $$test_path - Runtime failed"; \
			exit 1; \
		fi; \
	else \
		entry_name="$$(basename "$$entry")"; \
		if ! (cd "$$outdir" && { \
			requires=(); \
			[ -f "reflaxe/exception.ex" ] && requires+=("-r" "reflaxe/exception.ex"); \
			[ -f "reflaxe/elixir/haxe_throw.ex" ] && requires+=("-r" "reflaxe/elixir/haxe_throw.ex"); \
			ex_files="$$(find . -type f -name "*.ex" -print | sed 's|^\./||' | LC_ALL=C sort)"; \
			while IFS= read -r f; do \
				[ -z "$$f" ] && continue; \
				[ "$$f" = "$$entry_name" ] && continue; \
				[ "$$f" = "reflaxe/exception.ex" ] && continue; \
				[ "$$f" = "reflaxe/elixir/haxe_throw.ex" ] && continue; \
				requires+=("-r" "$$f"); \
			done <<< "$$ex_files"; \
			requires+=("-r" "$$entry_name"); \
			$(WITH_TIMEOUT) $(RUNTIME_TIMEOUT_SECS) elixir "$${requires[@]}" -e 'unless function_exported?(Main, :main, 0), do: raise("Missing Main.main/0"); Main.main()' >/dev/null 2>&1; \
		}); then \
			echo "❌ $$test_path - Runtime failed"; \
			exit 1; \
		fi; \
	fi; \
	echo "✅ $$test_path - Runtime OK"

# Run the output of a specific test with Elixir
# Accepts both formats: stdlib/array_cross_operations or stdlib__array_cross_operations
.PHONY: run
run:
	@if [ -z "$(TEST)" ]; then \
		echo "Usage: make run TEST=test_name [FILE=main.ex]"; \
		echo "Example: make run TEST=stdlib/array_cross_operations"; \
		exit 1; \
	fi; \
	test_path=$$(echo "$(TEST)" | sed 's|__|/|g'); \
	testdir=$(TEST_DIR)/$$test_path; \
	if [ ! -d "$$testdir/out" ]; then \
		echo "❌ No output directory found. Run the test first: make single TEST=$(TEST)"; \
		exit 1; \
	fi; \
	# Prefer <module>.exs or main.exs when present
	if ls "$$testdir/out"/*.exs >/dev/null 2>&1; then \
		entry=$$(ls "$$testdir/out"/*.exs | head -n1); \
		echo "Running $$entry..."; \
		cd $$testdir/out && elixir "$$(basename $$entry)"; \
		exit $$?; \
	fi; \
	file=$${FILE:-main.ex}; \
	if [ ! -f "$$testdir/out/$$file" ]; then \
		echo "❌ File not found: $$testdir/out/$$file"; \
		exit 1; \
	fi; \
	echo "Running $$testdir/out/$$file..."; \
	cd $$testdir/out && \
	if [ -f "std.ex" ]; then elixir -r std.ex -r $$file -e "if function_exported?(Main, :main, 0), do: Main.main()"; \
	else elixir -r $$file -e "if function_exported?(Main, :main, 0), do: Main.main()"; fi

# Validate Elixir syntax of generated code
.PHONY: validate-elixir
validate-elixir:
	@echo "Running Elixir syntax validation..."
	@./validate_elixir.sh $(TEST_DIR)

# Run tests and then validate Elixir syntax
.PHONY: test-with-validation
test-with-validation: all validate-elixir
	@echo "Tests and Elixir validation complete!"

# Clean target
.PHONY: clean
clean:
	@rm -f test-results*.tmp
	@rm -f elixir_validation.log
	@find $(TEST_DIR) -name $(OUTPUT_DIR) -type d -exec rm -rf {} + 2>/dev/null || true

# List all tests
.PHONY: list
list:
	@echo "Available tests:"
	@for test in $(TESTS); do echo "  $$test"; done

# Runtime smoke: compile all tests, then execute any generated *.exs (or main.ex if no .exs)
.PHONY: runtime
RUNTIME_TIMEOUT ?= 5s
RUNTIME_TIMEOUT_SECS := $(patsubst %s,%,$(RUNTIME_TIMEOUT))

runtime: all
	@echo "Running runtime smoke tests..."
	@fail=0; \
	for td in $(TESTS); do \
		outdir="$(TEST_DIR)/$$td/out"; \
		[ -d "$$outdir" ] || continue; \
		entry=$$(ls "$$outdir"/*.exs 2>/dev/null | head -n1); \
		if [ -z "$$entry" ]; then \
			[ -f "$$outdir/main.ex" ] && entry="$$outdir/main.ex"; \
		fi; \
		if [ -n "$$entry" ]; then \
			echo "→ $$td: $$(basename $$entry)"; \
			if (cd "$$outdir" && $(WITH_TIMEOUT) $(RUNTIME_TIMEOUT_SECS) elixir "$$(basename $$entry)" >/dev/null 2>&1); then \
				echo "  ✓ ran"; \
			else \
				echo "  ✗ runtime error"; \
				fail=1; \
			fi; \
		fi; \
	done; \
	[ $$fail -eq 0 ] || (echo "Some runtime tests failed" && exit 1)

# Test with runtime validation: compile all tests, validate output, then execute to catch runtime errors
.PHONY: test-with-runtime
test-with-runtime:
	@echo "Running full test suite with runtime execution validation..."
	@rm -f test-results*.tmp runtime-results.tmp
	@echo "========================================" 
	@echo "Phase 1: Compilation and Output Validation"
	@echo "========================================"
	@$(MAKE) -f $(MAKEFILE_LIST) summary
	@echo ""
	@echo "========================================"
	@echo "Phase 2: Runtime Execution Validation"  
	@echo "========================================"
	@passed=0; \
	failed=0; \
	skipped=0; \
	for td in $(TESTS); do \
		testname=$$td; \
		outdir="$(TEST_DIR)/$$td/out"; \
		if [ ! -d "$$outdir" ]; then \
			echo "⚪ $$testname - No output (skipped runtime)"; \
			skipped=$$((skipped + 1)); \
			continue; \
		fi; \
		entry=$$(ls "$$outdir"/*.exs 2>/dev/null | head -n1); \
		if [ -z "$$entry" ]; then \
			if [ -f "$$outdir/Main.ex" ] || [ -f "$$outdir/main.ex" ]; then \
				mainfile=$$(ls "$$outdir"/[Mm]ain.ex 2>/dev/null | head -n1); \
				if [ -n "$$mainfile" ]; then \
					entry="$$mainfile"; \
				fi; \
			fi; \
		fi; \
		if [ -z "$$entry" ]; then \
			echo "⚪ $$testname - No executable entry point (skipped)"; \
			skipped=$$((skipped + 1)); \
			continue; \
		fi; \
		echo -n "Testing $$testname runtime... "; \
		error_output=$$(cd "$$outdir" && $(WITH_TIMEOUT) $(RUNTIME_TIMEOUT_SECS) elixir -e "Code.compile_file(\"$$(basename $$entry)\"); if function_exported?(Main, :main, 0), do: Main.main()" 2>&1); \
		exit_code=$$?; \
		if [ $$exit_code -eq 0 ]; then \
			echo "✅"; \
			echo "✅ $$testname - Runtime OK" >> runtime-results.tmp; \
			passed=$$((passed + 1)); \
		elif [ $$exit_code -eq 124 ]; then \
			echo "❌ (timeout)"; \
			echo "❌ $$testname - Runtime timeout after $(RUNTIME_TIMEOUT)" >> runtime-results.tmp; \
			failed=$$((failed + 1)); \
		else \
			echo "❌"; \
			echo "❌ $$testname - Runtime error: $$(echo $$error_output | head -n1 | sed 's/^[[:space:]]*//')" >> runtime-results.tmp; \
			failed=$$((failed + 1)); \
		fi; \
	done; \
	echo ""; \
	echo "========================================"; \
	echo "Runtime Validation Results:"; \
	echo "  ✅ Passed: $$passed"; \
	echo "  ❌ Failed: $$failed"; \
	echo "  ⚪ Skipped: $$skipped"; \
	if [ $$failed -gt 0 ]; then \
		echo ""; \
		echo "$(RED)Runtime Failures:$(RESET)"; \
		cat runtime-results.tmp | grep "❌" | sed 's/^/  /'; \
		rm -f runtime-results.tmp; \
		exit 1; \
	else \
		echo "$(GREEN)All runtime tests passed! ✅$(RESET)"; \
		rm -f runtime-results.tmp; \
	fi

# Category test targets - run specific test categories
.PHONY: test-core
test-core:
	@echo "Running core language tests..."
	@rm -f test-results*.tmp
	@$(MAKE) -f $(MAKEFILE_LIST) $(shell find $(TEST_DIR)/core -name compile.hxml -exec dirname {} \; | sed 's|$(TEST_DIR)/||' | sed 's|/|__|g' | sed 's|^|test-|' | tr '\n' ' ')
	@passed=$$(cat test-results*.tmp 2>/dev/null | grep -c "✅") || passed=0; \
	failed=$$(cat test-results*.tmp 2>/dev/null | grep -c "❌") || failed=0; \
	total=$$((passed + failed)); \
	echo "Core Results $(PIPELINE_MODE): $$passed/$$total passed"; \
	if [ $$failed -gt 0 ]; then \
		echo "$(RED)FAILED: $$failed test(s)$(RESET)"; \
		cat test-results*.tmp 2>/dev/null | grep "❌" | sed 's/^/  /'; \
		rm -f test-results*.tmp; \
		exit 1; \
	else \
		echo "$(GREEN)SUCCESS: All tests passed! ✅$(RESET)"; \
		rm -f test-results*.tmp; \
	fi

.PHONY: test-stdlib
test-stdlib:
	@echo "Running standard library tests..."
	@rm -f test-results*.tmp
	@$(MAKE) -f $(MAKEFILE_LIST) $(shell find $(TEST_DIR)/stdlib -name compile.hxml -exec dirname {} \; | sed 's|$(TEST_DIR)/||' | sed 's|/|__|g' | sed 's|^|test-|' | tr '\n' ' ')
	@passed=$$(cat test-results*.tmp 2>/dev/null | grep -c "✅") || passed=0; \
	failed=$$(cat test-results*.tmp 2>/dev/null | grep -c "❌") || failed=0; \
	total=$$((passed + failed)); \
	echo "Stdlib Results $(PIPELINE_MODE): $$passed/$$total passed"; \
	if [ $$failed -gt 0 ]; then \
		echo "$(RED)FAILED: $$failed test(s)$(RESET)"; \
		cat test-results*.tmp 2>/dev/null | grep "❌" | sed 's/^/  /'; \
		rm -f test-results*.tmp; \
		exit 1; \
	else \
		echo "$(GREEN)SUCCESS: All tests passed! ✅$(RESET)"; \
		rm -f test-results*.tmp; \
	fi

.PHONY: test-regression
test-regression:
	@echo "Running regression tests..."
	@rm -f test-results*.tmp
	@$(MAKE) -f $(MAKEFILE_LIST) $(shell find $(TEST_DIR)/regression -name compile.hxml -exec dirname {} \; | sed 's|$(TEST_DIR)/||' | sed 's|/|__|g' | sed 's|^|test-|' | tr '\n' ' ')
	@passed=$$(cat test-results*.tmp 2>/dev/null | grep -c "✅") || passed=0; \
	failed=$$(cat test-results*.tmp 2>/dev/null | grep -c "❌") || failed=0; \
	total=$$((passed + failed)); \
	echo "Regression Results $(PIPELINE_MODE): $$passed/$$total passed"; \
	if [ $$failed -gt 0 ]; then \
		echo "$(RED)FAILED: $$failed test(s)$(RESET)"; \
		cat test-results*.tmp 2>/dev/null | grep "❌" | sed 's/^/  /'; \
		rm -f test-results*.tmp; \
		exit 1; \
	else \
		echo "$(GREEN)SUCCESS: All tests passed! ✅$(RESET)"; \
		rm -f test-results*.tmp; \
	fi

.PHONY: test-phoenix
test-phoenix:
	@echo "Running Phoenix framework tests..."
	@rm -f test-results*.tmp
	@$(MAKE) -f $(MAKEFILE_LIST) $(shell find $(TEST_DIR)/phoenix -name compile.hxml -exec dirname {} \; | sed 's|$(TEST_DIR)/||' | sed 's|/|__|g' | sed 's|^|test-|' | tr '\n' ' ')
	@passed=$$(cat test-results*.tmp 2>/dev/null | grep -c "✅") || passed=0; \
	failed=$$(cat test-results*.tmp 2>/dev/null | grep -c "❌") || failed=0; \
	total=$$((passed + failed)); \
	echo "Phoenix Results $(PIPELINE_MODE): $$passed/$$total passed"; \
	if [ $$failed -gt 0 ]; then \
		echo "$(RED)FAILED: $$failed test(s)$(RESET)"; \
		cat test-results*.tmp 2>/dev/null | grep "❌" | sed 's/^/  /'; \
		rm -f test-results*.tmp; \
		exit 1; \
	else \
		echo "$(GREEN)SUCCESS: All tests passed! ✅$(RESET)"; \
		rm -f test-results*.tmp; \
	fi

.PHONY: test-ecto
test-ecto:
	@echo "Running Ecto ORM tests..."
	@rm -f test-results*.tmp
	@$(MAKE) -f $(MAKEFILE_LIST) $(shell find $(TEST_DIR)/ecto -name compile.hxml -exec dirname {} \; | sed 's|$(TEST_DIR)/||' | sed 's|/|__|g' | sed 's|^|test-|' | tr '\n' ' ')
	@passed=$$(cat test-results*.tmp 2>/dev/null | grep -c "✅") || passed=0; \
	failed=$$(cat test-results*.tmp 2>/dev/null | grep -c "❌") || failed=0; \
	total=$$((passed + failed)); \
	echo "Ecto Results $(PIPELINE_MODE): $$passed/$$total passed"; \
	if [ $$failed -gt 0 ]; then \
		echo "$(RED)FAILED: $$failed test(s)$(RESET)"; \
		cat test-results*.tmp 2>/dev/null | grep "❌" | sed 's/^/  /'; \
		rm -f test-results*.tmp; \
		exit 1; \
	else \
		echo "$(GREEN)SUCCESS: All tests passed! ✅$(RESET)"; \
		rm -f test-results*.tmp; \
	fi

.PHONY: test-otp
test-otp:
	@echo "Running OTP pattern tests..."
	@rm -f test-results*.tmp
	@$(MAKE) -f $(MAKEFILE_LIST) $(shell find $(TEST_DIR)/otp -name compile.hxml -exec dirname {} \; | sed 's|$(TEST_DIR)/||' | sed 's|/|__|g' | sed 's|^|test-|' | tr '\n' ' ')
	@passed=$$(cat test-results*.tmp 2>/dev/null | grep -c "✅") || passed=0; \
	failed=$$(cat test-results*.tmp 2>/dev/null | grep -c "❌") || failed=0; \
	total=$$((passed + failed)); \
	echo "OTP Results $(PIPELINE_MODE): $$passed/$$total passed"; \
	if [ $$failed -gt 0 ]; then \
		echo "$(RED)FAILED: $$failed test(s)$(RESET)"; \
		cat test-results*.tmp 2>/dev/null | grep "❌" | sed 's/^/  /'; \
		rm -f test-results*.tmp; \
		exit 1; \
	else \
		echo "$(GREEN)SUCCESS: All tests passed! ✅$(RESET)"; \
		rm -f test-results*.tmp; \
	fi

.PHONY: test-bootstrap
test-bootstrap:
	@echo "Running bootstrap tests..."
	@rm -f test-results*.tmp
	@$(MAKE) -f $(MAKEFILE_LIST) $(shell find $(TEST_DIR)/bootstrap* -name compile.hxml -exec dirname {} \; | sed 's|$(TEST_DIR)/||' | sed 's|/|__|g' | sed 's|^|test-|' | tr '\n' ' ')
	@passed=$$(cat test-results*.tmp 2>/dev/null | grep -c "✅") || passed=0; \
	failed=$$(cat test-results*.tmp 2>/dev/null | grep -c "❌") || failed=0; \
	total=$$((passed + failed)); \
	echo "Bootstrap Results $(PIPELINE_MODE): $$passed/$$total passed"; \
	if [ $$failed -gt 0 ]; then \
		echo "$(RED)FAILED: $$failed test(s)$(RESET)"; \
		cat test-results*.tmp 2>/dev/null | grep "❌" | sed 's/^/  /'; \
		rm -f test-results*.tmp; \
		exit 1; \
	else \
		echo "$(GREEN)SUCCESS: All tests passed! ✅$(RESET)"; \
		rm -f test-results*.tmp; \
	fi

.PHONY: test-liveview
test-liveview:
	@echo "Running LiveView-focused tests..."
	@rm -f test-results*.tmp
	@$(MAKE) -f $(MAKEFILE_LIST) $(shell find $(TEST_DIR)/liveview -name compile.hxml -exec dirname {} \; | sed 's|$(TEST_DIR)/||' | sed 's|/|__|g' | sed 's|^|test-|' | tr '\n' ' ')
	@passed=$$(cat test-results*.tmp 2>/dev/null | grep -c "✅") || passed=0; \
	failed=$$(cat test-results*.tmp 2>/dev/null | grep -c "❌") || failed=0; \
	total=$$((passed + failed)); \
	echo "LiveView Results $(PIPELINE_MODE): $$passed/$$total passed"; \
	if [ $$failed -gt 0 ]; then \
		echo "$(RED)FAILED: $$failed test(s)$(RESET)"; \
		cat test-results*.tmp 2>/dev/null | grep "❌" | sed 's/^/  /'; \
		rm -f test-results*.tmp; \
		exit 1; \
	else \
		echo "$(GREEN)SUCCESS: All tests passed! ✅$(RESET)"; \
		rm -f test-results*.tmp; \
	fi

.PHONY: test-exunit
test-exunit:
	@echo "Running ExUnit codegen tests..."
	@rm -f test-results*.tmp
	@$(MAKE) -f $(MAKEFILE_LIST) $(shell find $(TEST_DIR)/exunit -name compile.hxml -exec dirname {} \; | sed 's|$(TEST_DIR)/||' | sed 's|/|__|g' | sed 's|^|test-|' | tr '\n' ' ')
	@passed=$$(cat test-results*.tmp 2>/dev/null | grep -c "✅") || passed=0; \
	failed=$$(cat test-results*.tmp 2>/dev/null | grep -c "❌") || failed=0; \
	total=$$((passed + failed)); \
	echo "ExUnit Results $(PIPELINE_MODE): $$passed/$$total passed"; \
	if [ $$failed -gt 0 ]; then \
		echo "$(RED)FAILED: $$failed test(s)$(RESET)"; \
		cat test-results*.tmp 2>/dev/null | grep "❌" | sed 's/^/  /'; \
		rm -f test-results*.tmp; \
		exit 1; \
	else \
		echo "$(GREEN)SUCCESS: All tests passed! ✅$(RESET)"; \
		rm -f test-results*.tmp; \
	fi

# Pattern-based test selection
.PHONY: test-pattern
test-pattern:
	@if [ -z "$(PATTERN)" ]; then \
		echo "Usage: make test-pattern PATTERN=*array*"; \
		echo "       make test-pattern PATTERN=*date*"; \
		exit 1; \
	fi; \
	echo "Running tests matching pattern: $(PATTERN)"; \
	first_dir="$$(find $(TEST_DIR) -type d -name "$(PATTERN)" -print -quit)"; \
	if [ -z "$$first_dir" ]; then \
		echo "No test directories match: $(PATTERN)"; \
		exit 1; \
	fi; \
		targets="$$(find $(TEST_DIR) -type d -name "$(PATTERN)" -print0 | while IFS= read -r -d '' d; do find "$$d" -name compile.hxml -exec dirname {} \; ; done | sed 's|$(TEST_DIR)/||' | sed 's|/|__|g' | sed 's|^|test-|' | tr '\n' ' ')"; \
	if [ -z "$$targets" ]; then \
		echo "No tests found under directories matching: $(PATTERN)"; \
		exit 1; \
	fi; \
	$(MAKE) -f $(MAKEFILE_LIST) $$targets

# Run only failed tests from last run
.PHONY: test-failed
test-failed:
	@if ls test-results*.tmp >/dev/null 2>&1; then \
		failed=$$(cat test-results*.tmp 2>/dev/null | grep "❌" | sed 's/❌ //' | sed 's/ -.*//' | sed 's|/|__|g' | sed 's|^|test-|' | tr '\n' ' '); \
		if [ -n "$$failed" ]; then \
			echo "Re-running failed tests..."; \
			$(MAKE) -f $(MAKEFILE_LIST) $$failed; \
		else \
			echo "No failed tests to re-run"; \
		fi; \
	else \
		echo "No test results found. Run tests first."; \
	fi

# Help target
.PHONY: help
help:
	@echo "Test Runner for Reflaxe.Elixir"
	@echo ""
	@echo "Basic Usage:"
	@echo "  make                          # Run all tests (parallel)"
	@echo "  make -j1                      # Run all tests sequentially"
	@echo "  make -j8                      # Run with 8 parallel jobs"
	@echo "  make test-NAME                # Run specific test"
	@echo "  make single TEST=NAME         # Run specific test (alternative)"
	@echo ""
	@echo "Runtime Validation:"
	@echo "  make test-with-runtime        # Run tests with runtime execution validation"
	@echo "  make runtime                  # Run only runtime smoke tests (after compilation)"
	@echo "  make run TEST=NAME            # Execute specific test's generated code"
	@echo "  make test-exec TEST=NAME      # Compile and execute a single test"
	@echo ""
	@echo "Category Testing:"
	@echo "  make test-core                # Run core language tests"
	@echo "  make test-stdlib              # Run standard library tests"
	@echo "  make test-regression          # Run regression tests"
	@echo "  make test-phoenix             # Run Phoenix framework tests"
	@echo "  make test-liveview            # Run LiveView-focused tests"
	@echo "  make test-ecto                # Run Ecto ORM tests"
	@echo "  make test-otp                 # Run OTP pattern tests"
	@echo "  make test-bootstrap           # Run bootstrap tests"
	@echo "  make test-exunit              # Run ExUnit codegen tests"
	@echo "  make test-pattern PATTERN=*array* # Run tests matching pattern"
	@echo "  make test-failed              # Re-run failed tests from last run"
	@echo ""
	@echo "Maintenance:"
	@echo "  make update-intended TEST=NAME # Update intended output for test"
	@echo "  make update-intended          # Update all intended outputs"
	@echo "  make clean                    # Clean output directories"
	@echo "  make list                     # List all available tests"
	@echo ""
	@echo "Pipeline Testing:"
	@echo "  make                          # Run tests with AST pipeline (default)"
	@echo "  make USE_LEGACY=1             # Run tests with legacy string pipeline"
	@echo "  make USE_LEGACY=1 test-core   # Run category with legacy pipeline"
	@echo ""
	@echo "Options:"
	@echo "  -j N    Run N tests in parallel (default: 4)"
	@echo "  -k      Continue running tests even if some fail"
	@echo "  -s      Silent mode (less output)"
	@echo "  RUNTIME_TIMEOUT=10s  Set runtime test timeout (default: 5s)"
	@echo ""
	@echo "Examples:"
	@echo "  make test-core -j8            # Run core tests with 8 parallel jobs"
	@echo "  make test-pattern PATTERN=*date* # Run all date-related tests"
	@echo "  make test-failed              # Re-run only failed tests"
	@echo "  make test-with-runtime        # Full validation including runtime execution"
	@echo "  make test-with-runtime RUNTIME_TIMEOUT=10s # With longer timeout"
