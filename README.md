# Flower for MiSTer FPGA

A Cyclone V arcade hardware core for the MiSTer DE10-Nano platform. The project implements the three Z80 processors, shared memory, tile and sprite video, and eight-voice PCM audio used by the US/Komax board.

## Screenshots

Captured from Flower (US) running on a MiSTer DE10-Nano.

| Title screen | Attract mode | Ranking and items |
| --- | --- | --- |
| ![Flower title screen](docs/images/flower-title.png) | ![Flower attract mode](docs/images/flower-attract-mode.png) | ![Flower ranking and item guide](docs/images/flower-ranking.png) |

## Build and install

1. Open Arcade-Flower.qpf in Quartus Prime Lite 17.0.2 or run the build from the repository root.

       quartus_sh --flow compile Arcade-Flower

2. Place output_files/Arcade-Flower.rbf in /media/fat/_Arcade/cores/.
3. Place releases/Flower (US).mra in /media/fat/_Arcade/.
4. Place your complete US/Komax flower.zip in the active games/mame directory on the MiSTer.
5. Open **Arcade → Flower (US)**.

The MRA expects all 21 parts, including the seven PROMs. Its expected MD5 for the assembled stream is 2f55e968ddc87bd6f4c1c8769cd7aaf6. Game ROMs are supplied separately.

## Controls

| MiSTer input | Arcade action |
| --- | --- |
| Directional pad | Move |
| A | Laser |
| B | Missile |
| X | Cutter |
| Select / Back | Coin |
| Start | Start one player |
| R / RB | Start two players with two credits |

## Simulation

Run the regression with Verilator and a C++ compiler.

    verilator --lint-only -Wall -Irtl rtl/flower_top.sv
    make -C sim

The testbench exercises the ROM loader, CPU buses and interrupts, video rendering, inputs, and 48 kHz PCM. It writes PPM frames and a two-second WAV in sim/. To generate a self-contained synthetic test MRA, run the following command and install it beside the game MRA.

    make -C sim demo

See the [hardware notes](docs/HARDWARE.md) for the architecture and verification scope.

## Licensing

See [LICENSE](LICENSE), [additional license texts](licenses/), and the notices in the corresponding source files. The framework is derived from [Template MiSTer](https://github.com/MiSTer-devel/Template_MiSTer/tree/d6324f239f43d3b357ddcd82326e10533e32af6e). The TV80 source was imported from [Arcade IGSPGM MiSTer](https://github.com/MiSTer-devel/Arcade-IGSPGM_MiSTer/tree/6f757e42779a93e940134018c25f08aafaf95b93/rtl/tv80).
