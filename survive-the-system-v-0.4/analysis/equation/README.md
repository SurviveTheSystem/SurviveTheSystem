# A plant design as an equation (2026-12-22)

dN/dt = r N (1 - N/K) - D N, N adults per m2 (core/evo_equation.gd, Designer tab Population).
- r from the genes (Euler-Lotka: age at first seeds T, seeds per s B, adult life L).
- 1/K = 1/K_space + 1/K_soil. K_space: adult crowns over 32 % of the ground. K_soil: soil / matter per adult.
- D: share of the plants killed per s at random. Settles at K (1 - D/r), lost at D >= r.
The two constants (32 %, 1.6 matter per adult matter) were fitted on the tree, sun bush and fast sun herb.

Checked on one-species worlds (check.gd, 20 to 50 m, one run each; final_check.txt: new seeds):
- rich soil, D/r 0 to 0.6: within about 30 %.
- D/r 0.7 to 0.76: fast herb holds as predicted; tree and sun bush lost or nearly (predicted small).
- D/r 1.3: all lost, as predicted.
- poor soil: within about 1.6x; too poor to ever seed: predicted in the 4 cases tried.
Not checked: light below 1, real perturbation events (patches, not random plants), other designs.
Not in it: other species, animals, spreading across the ground.

# Several species (core/evo_mix.gd)

Each species' logistic, its r and K changed by the others: light they leave, room they leave,
seeds that win a free spot. A species stays if its growth when rare among the others is > 0.
Simulated: mix.gd (36 to 40 m, 40 of each sown at 0, 300, 500 s; 1,000 to 1,600 s; one run each).

The model was changed twice after comparing with the first mixes (seedlings really there;
random discs jam at 54.7 %). Then, on 6 mixes not used for that (mix_predicted_unseen.txt, last
part of mix_simulated.txt): stays / lost right for 15 of 17 species. Wrong: tree among fast
herbs at D 0.02 (said stays, growth when rare +0.003; lost), tree among all five (said lost,
-0.005; it was still there at 1,172 s). Numbers are rough. Worst: fast herb with tree and sun
bush (0.42 said, 0.006 seen); tree against sun bush (said tree wins; the bush, there first, held).

Known miss: a species whose seeds need shade can live in its own shade once planted (shade-sun
bush); the equation says it is lost in full sun.

# Why the shade herb is patchy (why.py)

200 m world, tree + shade herb. Ground above which crowns stand: the same in squares with
(almost) no herb as in dense ones (0 / 1 / 2 crowns: 0.20 / 0.63 / 0.16). At 2,000 s: 11,461
herbs, 15 empty 10 m squares of 400. At 4,000 s: 17,128, none empty. It was still spreading.

# All five species with patch perturbations (five.gd, five.py)

40 m, 40 of each sown at 0, 300, 500 s; then events of 6 m radius killing 90 %, at mean rate D.
Six runs, one seed, 2,700 to 3,300 s. All five never stayed. Four stayed at D 0.003 (all but the
shade herb); at 0.006 the shade-sun bush was nearly gone. The equation (five_predicted.txt) put
the best D at 0.006 to 0.01: too high. Its clear calls (growth when rare beyond 0.005 either way)
were right for 12 of 17. Main misses: shade-sun bush said to stay at D >= 0.006 (lost or nearly),
fast herb said lost at 0.003 (stayed). The equation kills plants one by one; these are patches.

# Shade herb sown late (late.gd, late_simulated.txt)

As above at D 0.003, but 300 shade herbs at 1000 s, to 4000 s. Seeds 21, 22, 23: the herb died out
in all three (last seen 2250, 1750, 2750 s). The other four stayed in all three.
Without the two bushes (one run, seed 21): it lasted to 3000 s, then died out too. So the bushes
speed it up but aren't the whole cause; patches opening the canopy are the likely rest (not isolated:
the fast herb was there too).

# Faster shade herb (herbs.gd, faster.gd, faster.py)

The adult herb's best light was 0.1 but it sprouts in 0.13 to 0.3: too bright for its adults.
A: adult light_opt 0.2. First seeds at 44 s (was 158) in light 0.22. B: A + 0.75 wide, seedling
0.25 high, growth 0.6, stage_time 3: 24 s. Late sowing, D 0.003, seeds 21 to 23, 2,500 to 2,900 s:
all five alive at the end in all 6 runs. With B the shade-sun bush falls to 237 to 313; with A 331 to 621.
Not run: longer, or without perturbation (does the herb take over?).

# Long run (long.gd, long.py, photo.gd, long_photos/)

Herb A, D 0.003, seeds 21 to 23, all to 10,000 s: all five species alive throughout in all three.
Side photos: living plants within 7 m of the camera are hidden, so the bare foreground isn't real.
