# rayvec — common tasks. `make` (or `make help`) lists them.

.DEFAULT_GOAL := help
.PHONY: help build test test-native fmt bench clean

help: ## List the targets
	@grep -E '^[a-z-]+:.*## ' $(MAKEFILE_LIST) | awk 'BEGIN {FS = ":.*## "} {printf "  %-12s %s\n", $$1, $$2}'

build: ## The native binary, ./rayvec
	rm -f rayvec
	ray build --native --release --no-stubs -o rayvec src/main.ray

test: ## Tests on the VM
	ray test

test-native: ## The same tests as native binaries
	ray test --native

fmt: ## Format the sources
	ray fmt -w src tests

bench: build ## Recall and speed of the index against brute force: uniform and clustered vectors
	./rayvec bench --n 20000 --dim 64 --queries 200
	./rayvec bench --n 20000 --dim 64 --queries 200 --ef 128
	./rayvec bench --n 20000 --dim 64 --queries 200 --clusters 200

clean: ## Remove the binary
	rm -f rayvec
