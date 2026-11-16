# Canary replay results (2026-11-16)

Scripts: research/lab/ (or lab/canary/): fetch5m.py (Binance ETHUSDT 5m closes + USD volume, last 365 days, data-api.binance.vision), replay.py (strategy sleeves), analyze.py (canary controller, windows), aimd.py (capacity maths), vr_check.py (V_R correction).
Data: 105,122 five-minute bars, ETH 3080 -> 1820 (a bear year, single path).

## Model (assumptions that drive results; treat as plausibility, not evidence)
- Position maths: v4/v3 concentrated-liquidity holdings; value = x*P + y; fees accrue to a position if the bar CLOSE is in its range (overstates narrow ranges).
- Fee per unit liquidity = f * volume-share * 2*sqrt(P) * tau_eff. tau_eff is the only fee knob: 0.12 poor pool, 0.24 fair pool (full-range twin hedged alpha about 0), 0.5 rich pool.
- Rebalance cost 7 bp of traded notional + $10 gas. No MEV, no real pool liquidity profile, volume proportional to Binance volume.
- Strategies: twin (full range), inc (+-12%, re-centre on exit), adapt (width = 2.5 x 24h vol), lazy (+-35%), tight (+-0.75%), mal (adapt plus a 25% sleeve loss at 25% into the window).
- Controller: AIMD a=1%, w0=1%, wmax=20%, halve on loss; win = candidate beats max(incumbent, twin) in the epoch. Windows: 120 days, start every 10 days (25 windows, heavily overlapping: about 3 independent).
- Scoring modes: raw USD return vs hedged (return minus delta * ETH return, delta from the position's ETH value).

## Findings
1. First attempts were wrong: fee model with no background liquidity gave tight +648,379% (absurd); naive low fee level made everything lose. Calibrated against the twin's break-even instead.
2. tight is excluded from conclusions: bar-close fee attribution overstates it; results are artefacts.
3. Controller weights follow true quality (adapt, 1-day epochs, hedged scoring): poor pool avg weight 0.4% (vault effect +1 bp/yr), fair pool 4.9% (+140 bp/yr), rich pool 11.7% (+670 bp/yr, 13 of 25 windows reach the 20% cap).
4. Scoring matters: raw scoring gave adapt 1.8% (fair) and 3.4% (rich) vs hedged 4.9% and 11.7%. Raw comparisons are dominated by delta differences, so same-pool pairing does NOT cancel the market unless exposures are matched. Score on delta-adjusted excess.
5. Malicious candidate: identical weights to adapt until the rug (cannot be detected in advance); cost -13 to -369 bp/yr annualised (one-off 0.1-1.2% of vault at weights 1-5%). Bounded by weight x loss, not by w_max alone: a patient rugger could ramp to 20% and drain it. Bond must be sized to w_max x NAV, or Leash's per-action value bound must limit sleeve loss per epoch.
6. Curator revenue (20% fee on hedged excess over twin, HWM, $50M vault): fair pool $34k-173k/yr at weights 1-5% (noisy; weights concentrate on winning streaks), about $0 in the poor pool. The real prize is promotion to incumbent, not the ramp.
7. Daily win rates of a modestly better strategy are about 50%, so capacity stays near 2ap/(1-p) (aimd.py): the signal is weak at 1-day epochs.

## Not shown
Real v4 pool liquidity and volume, within-bar price paths, MEV, multiple years or regimes, interaction between sleeves, adaptive attackers.

## Range-matched twin test (improvement 1) [rangetwin.py, 25 overlapping 120-day windows, hedged scoring, 1-day epochs]
Candidate "static3" = a +-3% range chosen once and never changed (no skill, only a concentrated range). Benchmark variants: full-range twin only vs full-range twin AND the candidate's own static range twin (exact on-chain via getFeeGrowthInside with a 1-wei probe).
| fee level | candidate | benchmark | win rate | avg weight | vault effect bp/yr | curator revenue $/yr (50M vault) |
|---|---|---|---|---|---|---|
| fair 0.24 | static3 | full twin only | 40.6% | 2.46% | +133.5 | 35,736 |
| fair 0.24 | static3 | + range twin | 0.0% | 0.02% | +1.0 | 0 |
| fair 0.24 | adapt | full twin only | 48.2% | 4.81% | +150.3 | 172,824 |
| fair 0.24 | adapt | + range twin | 41.0% | 3.55% | +112.5 | 86,896 |
| rich 0.5 | static3 | full twin only | 18.7% | 1.22% | +88.1 | 181,185 |
| rich 0.5 | static3 | + range twin | 0.0% | 0.02% | +3.3 | 0 |
| rich 0.5 | adapt | full twin only | 77.5% | 11.41% | +681.3 | 1,469,630 |
| rich 0.5 | adapt | + range twin | 70.3% | 9.71% | +555.2 | 992,152 |
Findings: (1) with only the full-range twin a do-nothing concentrated range earns capacity and fees (paid for concentration); the range-matched twin drives both to about zero. (2) Value of active re-ranging itself, adapt minus its own static twin: fair pool -5.0%/yr (sd 8.3 across windows), i.e. adapt's earlier apparent alpha came from range choice, not active skill; rich pool +77%/yr (sd 18.8), a fee-model-driven number I do not trust. (3) adapt still beats the incumbent (+-12% re-centre) in the sim, so its vault effect stays positive; the benefit is real relative to the incumbent but should not be sold as active-management skill. (4) Windows overlap heavily (about 3 independent), single bear year.
