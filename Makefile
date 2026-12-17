PORT ?= 8080
TARGET := wasm32-unknown-unknown
WASM := target/$(TARGET)/release/nightfall.wasm

.PHONY: build serve test
build:
	cargo build --target $(TARGET) --release
	wasm-bindgen --target web --out-dir web/pkg --no-typescript $(WASM)

serve: build
	python3 -m http.server $(PORT) --bind 127.0.0.1 --directory web

test: build
	node tests/smoke.mjs
