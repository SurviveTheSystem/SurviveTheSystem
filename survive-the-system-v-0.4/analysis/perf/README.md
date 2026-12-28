# Evo lab performance (2026-12-22)

Machine: Intel Core Ultra 7 265H (16 threads), Intel integrated graphics, 32 GB RAM (3-5 GB free during the tests).
Test: the lab, drawn at 1280x720, one world, small immortal plants (0.5 m) on a grid, no births or deaths.
Normal speed = 4 simulated s per real s (2 steps x 60 frames). Limit: under 40 FPS (CPU) or under 2 sim-s/s (2x slower).
Each run stops itself if free memory falls under 800 MB. Raw results: cpu.txt, gpu.txt, gpu_size.txt (perf.gd, sweep.py).

## CPU (GDScript)
| world | plants at the limit | FPS | sim-s/s |
|---|---|---|---|
| 100 m | ~20,000 (25,000: 36 FPS) | 44 | 2.7 |
| 200 m | ~20,000 (25,000: 32 FPS) | 41 | 2.6 |
| 400 m | ~15,000 (20,000: 37 FPS) | 46 | 2.9 |
| 800 m | < 10,000 (10,000: 37 FPS) | - | - |

## GPU
| world | plants | FPS | sim-s/s |
|---|---|---|---|
| 300 m | 90,000 | 59 | 3.8 |
| 375 m | 140,000 (max) | 41 | 2.5 |
| 400 m | 160,000 | 44 | 1.7 (too slow) |
| 600 m | 100,000 (max world) | 39 | 2.1 |
| 700 m | 20,000 | 40 | 1.9 (too slow) |

## Peaks
- CPU: the light (canopy) update runs once every 8 steps, all at once: 160 ms at 50,000 plants (a normal step ~20 ms).
  Frames every 8th step take 3-7x the others.
- GPU: no peaks from plants; the light grid (1 m cells x 64 height layers, 3 buffers) grows with the world's area:
  ~770 MB and ~70 ms to clear every 8 steps at 1,000 m. 2,000 m was not tried (~3 GB).

## After the light changes (same day)
Changes: light layers only up to 40 m (41 at 1 m, 21 at 2 m, was always 64); CPU canopy built over the
`every` steps (an 8th of the plants each step) and cleared/summed only where crowns are.
Checks (lighttest.gd): all-at-once canopy = old code exactly; GPU = CPU within 0.00005; spread canopy =
all-at-once except next to plants that died during the cycle.

CPU step times without drawing (old -> new):
- 200 m, 50,000 plants: mean 42 -> 36 ms, worst 174 -> 55 ms (the rest: plant grid rebuild every 8 steps)
- 800 m, 10,000 plants: mean 12 -> 8 ms, worst 74 -> 15 ms

CPU in the lab (limit: 2 sim-s/s; frame peaks ~135 ms -> ~55 ms, almost no spikes left):
| world | before | after |
|---|---|---|
| 100-200 m | ~20,000 | ~20,000 |
| 400 m | ~15,000 | ~20,000 |
| 800 m | < 10,000 | > 15,000 |

GPU worlds (20,000 plants): light peak at 1,000 m 85 -> 53 ms (1 m layers) -> 30 ms (2 m layers).
Limit: 600 -> 700 m (1 m layers), 800 m (2 m layers); 1,000 m still too slow (1.2 sim-s/s).
Remaining area cost on the GPU: the plant grid (rebuilt every step when plants take room) is prefix-summed
by ONE GPU thread over all cells (62,500 at 1,000 m): ~10 ms per step. Not changed yet.
Memory was short during these runs (1-2.5 GB available): numbers are a few % noisy.

## After the parallel grid scan (same day)
The GPU contact grids' prefix sum ran on ONE thread over every cell, every step (plants taking room).
Now 3 passes over blocks of 256 cells (same sums); movers' and plants' grids built in the same
dispatches when both are due. Checked: gridtest.gd (each agent listed once, in its cell), all suites.

GPU, 20,000 plants (sim-s/s; limit 2):
| world | before (1 m layers) | 1 m layers | 2 m layers |
|---|---|---|---|
| 800 m | 1.7 | 3.6 | 3.8 |
| 1,000 m | 1.2 | 3.3 | 3.7 |
| 1,200 m | - | 2.6 | 3.7 |
| 1,500 m | - | 1.4 | 3.0 |

GPU, most plants (1 m layers): 140,000 at 375 m 2.5 -> 3.3; 160,000 at 400 m 1.7 -> 2.8;
200,000 at 450 m 2.2 (4.3 GB used: not pushed further, memory short).
Remaining peaks (1 m layers, big worlds): the GPU light update wipes the whole light grid every 8 steps.
