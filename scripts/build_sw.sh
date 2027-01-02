#!/bin/sh
# Build a C program into an instruction memory image.
#   scripts/build_sw.sh [source.c] [output.hex]   (default: sw/soc_demo.c sw/imem_init.hex)
# The output has exactly 4096 lines because Vivado needs one line per word (UG901).
set -e
cd "$(dirname "$0")/.."
src=${1:-sw/soc_demo.c}; hex=${2:-sw/imem_init.hex}; P=${CROSS:-riscv64-unknown-elf-}
mkdir -p build/sw; elf=build/sw/$(basename "$src" .c).elf
${P}gcc -march=rv32i_zicsr -mabi=ilp32 -Os -Wall -Wextra -ffreestanding -nostdlib -nostartfiles \
    -Wl,--no-relax,--build-id=none -T sw/link.ld -o "$elf" sw/crt0.S "$src" -lgcc
${P}objcopy -O binary -j .text "$elf" "$elf.bin"
od -An -v -tx4 -w4 "$elf.bin" | tr -d ' ' |
    awk '{ print } END { for (; NR < 4096; NR++) print "00000013" }' > "$hex"
echo "$hex: $(($(wc -c < "$elf.bin") / 4)) words used, $(wc -l < "$hex") lines"
