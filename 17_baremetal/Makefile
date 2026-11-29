# 17_baremetal: bare-metal Cortex-A9 console + autograder prototype (ARM ELF) and its MIPS test image.
# Toolchains: Vivado/SDK 2019.1 arm-none-eabi-gcc, system mips-linux-gnu-gcc.  Build only; run_baremetal.tcl runs it.
ARM_PRE  ?= /tools/Xilinx/SDK/2019.1/gnu/aarch32/lin/gcc-arm-none-eabi/bin/arm-none-eabi
MIPS_PRE ?= mips-linux-gnu
MIPS_CC   = $(MIPS_PRE)-gcc -mips1 -march=mips1 -mabi=32 -mno-abicalls -msoft-float -mno-dsp -mno-branch-likely \
            -fno-PIE -fno-pic -O1 -ffreestanding -fno-builtin -nostdlib -G0 -Wall -Wa,-mno-pdr
ARM_CC    = $(ARM_PRE)-gcc -mcpu=cortex-a9 -marm -mfloat-abi=soft -O2 -ffreestanding -fno-builtin -nostdlib -Wall -Wextra -Iarm

all: arm/grader.elf mips/grader_tests.hex
arm/grader.elf mips/grader_tests.hex: Makefile

mips/grader_tests.o: mips/grader_tests.c
	$(MIPS_CC) -c $< -o $@
mips/grader_tests.elf: mips/grader_tests.o mips/link.ld
	$(MIPS_PRE)-ld -T mips/link.ld --no-warn-rwx-segments -o $@ $<
mips/grader_tests.bin: mips/grader_tests.elf
	$(MIPS_PRE)-objcopy -O binary $< $@
mips/grader_tests.hex arm/mips_image.h: mips/grader_tests.bin tools/bin2words.py
	python3 tools/bin2words.py $< mips/grader_tests.hex arm/mips_image.h
arm/grader.elf: arm/start.S arm/main.c arm/link.ld arm/mips_image.h
	$(ARM_CC) -T arm/link.ld -Wl,--build-id=none -Wl,-Map=arm/grader.map arm/start.S arm/main.c -lgcc -o $@
	$(ARM_PRE)-size $@

disasm: arm/grader.elf mips/grader_tests.elf
	$(ARM_PRE)-objdump -d arm/grader.elf > arm/grader.dis
	$(MIPS_PRE)-objdump -d mips/grader_tests.elf > mips/grader_tests.dis
clean:
	rm -f arm/*.elf arm/*.map arm/*.dis arm/mips_image.h mips/*.o mips/*.elf mips/*.bin mips/*.hex mips/*.dis
.PHONY: all disasm clean
