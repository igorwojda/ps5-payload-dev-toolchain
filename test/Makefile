# The setup README.md gives projects, run from test/: one line sets
# PS5_PAYLOAD_SDK and everything the SDK needs, installing it the first time.
include $(shell ../ps5toolchainw makefile)

build/hello.elf: hello.c
	mkdir -p build
	$(PS5_PAYLOAD_SDK)/bin/prospero-clang -o $@ $<
