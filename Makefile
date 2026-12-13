# Developer entry points. CI runs these same targets, so "passing locally" and
# "passing in CI" cannot drift apart.
#
#   make check     everything CI runs
#   make preflight check required tools are on PATH
#   make test      offline suite
#   make test-one FILTER=codex   one spec

NVIM ?= nvim
LUA_PATHS := lua plugin tests scripts assets/demo/init.lua
SH_PATHS := assets/demo/fake-claude assets/demo/seed-repo.sh $(wildcard scripts/*.sh)
CHECK_GATES := lint typecheck test docs

.PHONY: check preflight test test-one fmt lint typecheck docs coverage demo hooks integration help

help: ## Show this help
	@grep -hE '^[a-z-]+:.*##' $(MAKEFILE_LIST) | sed 's/:.*##/\t/' | expand -t22

check: ## Everything CI runs
	@failed=; summary=; \
	for gate in $(CHECK_GATES); do \
		echo ""; \
		echo "==> $$gate"; \
		if $(MAKE) --no-print-directory $$gate; then \
			summary="$$summary PASS:$$gate"; \
		else \
			summary="$$summary FAIL:$$gate"; \
			failed="$${failed:+$$failed }$$gate"; \
		fi; \
	done; \
	echo ""; \
	echo "==> check summary"; \
	for result in $$summary; do \
		status=$${result%%:*}; \
		gate=$${result#*:}; \
		printf '%-4s %s\n' "$$status" "$$gate"; \
	done; \
	if [ -n "$$failed" ]; then \
		echo "make check: FAILED ($$failed)"; \
		exit 1; \
	fi; \
	echo "make check: PASS"

preflight: ## Check required tools are on PATH
	@missing=; \
	for tool in nvim stylua luacheck shellcheck lua-language-server; do \
		command -v "$$tool" >/dev/null 2>&1 || missing="$$missing $$tool"; \
	done; \
	if [ -n "$$missing" ]; then \
		echo "preflight: missing required tool(s):$$missing"; \
		for tool in $$missing; do \
			if [ "$$tool" = "lua-language-server" ]; then \
				echo "  $$tool: add Mason's bin directory to PATH:"; \
				echo '    export PATH="$$HOME/.local/share/nvim/mason/bin:$$PATH"'; \
			else \
				echo "  $$tool: brew install $$tool"; \
			fi; \
		done; \
		exit 1; \
	fi; \
	echo "preflight: nvim, stylua, luacheck, shellcheck, lua-language-server found"

test: ## Offline test suite
	$(NVIM) --headless -l tests/run_tests.lua

test-one: ## One spec: make test-one FILTER=codex
	@test -n "$(FILTER)" || { echo "usage: make test-one FILTER=<substring>"; exit 2; }
	$(NVIM) --headless -l tests/run_tests.lua --filter $(FILTER)

integration: ## Real agent runs — COSTS MONEY. make integration ADAPTERS="codex"
	XDG_DATA_HOME=$$(mktemp -d) $(NVIM) --headless -l tests/run_tests.lua --integration $(ADAPTERS)

fmt: ## Format Lua in place
	stylua $(LUA_PATHS)

lint: ## stylua --check, luacheck, shellcheck
	stylua --check $(LUA_PATHS)
	luacheck $(LUA_PATHS)
	@command -v shellcheck >/dev/null && shellcheck $(SH_PATHS) || echo "shellcheck not installed — skipping"

typecheck: ## lua-language-server diagnostics
	@command -v lua-language-server >/dev/null 2>&1 || { \
		echo "typecheck: lua-language-server is not on PATH"; \
		echo "  add Mason's bin directory to PATH:"; \
		echo '  export PATH="$$HOME/.local/share/nvim/mason/bin:$$PATH"'; \
		exit 1; \
	}
	@VIMRUNTIME="$$($(NVIM) --headless -c 'echo $$VIMRUNTIME' -c 'quit' 2>&1)" \
		lua-language-server --check . --checklevel=Warning --logpath=/tmp/hangar-lls

docs: ## Assert docs match the code
	$(NVIM) --headless -l scripts/check-docs.lua

coverage: ## Test suite with luacov report
	eval "$$(luarocks path)" && HANGAR_COVERAGE=1 $(NVIM) --headless -l tests/run_tests.lua && luacov \
		&& sed -n '/^Summary$$/,$$p' luacov.report.out

demo: ## Re-record assets/demo.gif from assets/demo.tape
	vhs assets/demo.tape

hooks: ## Install the git hooks into .git/hooks
	install -m 755 scripts/hooks/pre-commit .git/hooks/pre-commit
	install -m 755 scripts/hooks/commit-msg .git/hooks/commit-msg
	@echo "installed .git/hooks/pre-commit (runs 'make lint')"
	@echo "installed .git/hooks/commit-msg (strips Claude-Session: trailers)"
