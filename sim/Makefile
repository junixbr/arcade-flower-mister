VERILATOR ?= verilator
RTL := ../rtl/flower_top.sv
RTL_DEPS := $(filter-out $(RTL),$(wildcard ../rtl/*.sv)) $(wildcard ../rtl/cpu/*.v)
SIM := obj_dir/Vflower_top

.PHONY: all clean demo
all: $(SIM)
	./$(SIM) flower_bars.ppm flower_scene.ppm flower_scene_flip.ppm

demo: $(SIM)
	python3 pack_demo.py $(SIM) "../releases/Flower - Audio and Video Test.mra"

$(SIM): $(RTL) $(RTL_DEPS) flower_tb.cpp flower_scene.h Makefile
	$(VERILATOR) -Wall -I../rtl --cc --exe --build -j 2 --top-module flower_top $(RTL) flower_tb.cpp

clean:
	rm -rf obj_dir flower_bars.ppm flower_scene.ppm flower_scene_flip.ppm flower_shapes.ppm flower_audio.wav
