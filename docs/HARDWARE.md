# Hardware notes

The implementation follows the US/Komax machine in the [MAME Flower driver](https://github.com/mamedev/mame/blob/774a180df2b6ef9c53e48337792256817c50f768/src/mame/misc/flower.cpp). The MRA specifies the order and CRC-32 of the original ROM parts.

## Clock and interrupt domains

The arcade PLL runs at 73.728 MHz. Synchronous enables provide 4.608 MHz for the three Z80 processors, 6.144 MHz for pixels, and 48 kHz for audio output. The raster totals 384 × 264, with 288 × 224 visible pixels and a refresh rate of approximately 60.606 Hz. Both game processors receive a VBLANK IRQ. The primary game processor receives coin NMI. The audio processor receives periodic IRQ at 90 Hz and a gated sound-command NMI.

## ROM stream

| Start offset | Contents |
| --- | --- |
| 00000 | Primary game program |
| 08000 | Secondary game program |
| 10000 | Audio program |
| 14000 | Text graphics |
| 16000 | Tile graphics |
| 1E000 | Sprite graphics |
| 26000 | Audio samples |
| 2E000 | Volume lookup |
| 32000 | RGB palette PROMs |
| 32300 | Auxiliary PROMs |

The loader expects 206,880 bytes at index 0 and checks ordering, length, and CRC-16 readback. At index 254 it accepts eight DIP bytes and uses the first two, with defaults FF and 9D. CPU execution starts once both transfers have completed. Graphics bytes are inverted during loading, as specified by the MAME ROM regions.

## Video and audio

Synchronous tile and palette lookups share the raster with a double-buffered sprite line renderer. The audio sequencer reads eight sample channels and the volume lookup, advances their phases, and produces saturated signed 16-bit mono PCM. The same signal feeds both MiSTer outputs. Several details of the original analog sound, auxiliary PROMs, and sprite priorities remain uncertain.

## Verification

The source baseline passed Verilator lint and the regression suite. The DE10-Nano ran the US set through its attract sequence. Gameplay input checks used a virtual controller on the physical MiSTer. Physical audio measurements and exhaustive playthrough validation are pending.

The Quartus 17.0.2 baseline used Standard Fit with seed 2 and four timing corners. Its lowest setup slack was +0.323 ns for the internal HDMI clock and +1.620 ns for the arcade clock. The corresponding lowest hold margins were +0.074 ns and +0.078 ns. These figures describe the verified baseline build. The framework does not specify external board delays for every port.
