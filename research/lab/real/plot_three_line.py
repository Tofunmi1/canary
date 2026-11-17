import sys, json
import numpy as np
import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt
d = json.load(open(sys.argv[1])); out = sys.argv[2]
SURF, INK, INK2, GRID = "#fcfcfb", "#0b0b0b", "#52514e", "#e6e5e1"
C_PASS, C_NAIVE, C_CAN = "#2a78d6", "#eb6834", "#1baf7a"
panels = list(d["panels"].items())
titles = {
    "Volatility-adaptive curator": "Volatility-adaptive curator",
    "Aggressive curator (re-centres at +-2%)": "Aggressive curator (re-centres at +-2%)",
    "Rugger (adaptive, then a 25% loss on day 40)": "Rugger: adaptive, then a 25% loss on day 40",
    "Sleeper (synthetic: +0.2%/day for 60 days, then -50% in a day)": "Sleeper (synthetic stress test): earns trust, then loses 50%",
}
fig, axs = plt.subplots(2, 2, figsize=(11, 7.2), sharex=True, sharey=True, facecolor=SURF)
x = np.arange(1, d["days"] + 1); passive = np.array(d["passive"])
for ax, (name, p) in zip(axs.flat, panels):
    ax.set_facecolor(SURF)
    nv, cv = np.array(p["naive"]), np.array(p["canary"])
    ax.plot(x, nv, color=C_NAIVE, lw=2, solid_capstyle="round")
    ax.plot(x, cv, color=C_CAN, lw=3.2, solid_capstyle="round")
    ax.plot(x, passive, color=C_PASS, lw=1.4, ls=(0, (4, 3)))
    ax.axhline(100, color=GRID, lw=1, zorder=0)
    for s, y, c in ((nv[-1], nv[-1], C_NAIVE), (cv[-1], cv[-1], C_CAN)):
        ax.plot([x[-1]], [y], "o", ms=6, color=c, mec=SURF, mew=2)
    ax.text(x[-1] + 2, nv[-1], f"{nv[-1]-100:+.0f}%", color=INK, fontsize=9, va="center")
    # Canary and passive end near each other; stagger the labels
    dy = -4 if abs(cv[-1] - passive[-1]) < 3 else 0
    sep = abs(cv[-1] - passive[-1]) >= 3
    below = cv[-1] < passive[-1]
    ax.text(x[-1] + 2, cv[-1] + (-3 if (sep and below) else 3), f"{cv[-1]-100:+.1f}%", color=INK, fontsize=9, va="center")
    if sep:
        ax.text(x[-1] + 2, passive[-1] + (3 if below else -3), f"{passive[-1]-100:+.1f}%  passive", color=INK2, fontsize=9, va="center")
    ax.set_title(titles[name], fontsize=10.5, color=INK, loc="left", pad=8)
    for sp in ("top", "right"): ax.spines[sp].set_visible(False)
    for sp in ("left", "bottom"): ax.spines[sp].set_color(GRID)
    ax.tick_params(colors=INK2, labelsize=9, length=0)
    ax.set_xlim(0, d["days"] + 22); ax.grid(axis="y", color=GRID, lw=0.8); ax.set_axisbelow(True)
for ax in axs[1]: ax.set_xlabel("day", color=INK2, fontsize=9)
for ax in axs[:, 0]: ax.set_ylabel("value of 100 deposited", color=INK2, fontsize=9)
axs[0, 0].set_ylim(25, 130)
from matplotlib.lines import Line2D
h = [Line2D([0], [0], color=C_PASS, lw=1.4, ls=(0, (4, 3))), Line2D([0], [0], color=C_NAIVE, lw=2), Line2D([0], [0], color=C_CAN, lw=3.2)]
fig.legend(h, ["Passive full-range LP", "Naive: 100% of capital to the curator", "Canary: curator starts at 1% and earns the rest"],
           loc="upper center", ncol=3, frameon=False, fontsize=9.5, labelcolor=INK, bbox_to_anchor=(0.5, 0.955))
fig.suptitle("Same pool, same 180 days of real swaps: what each way of following a curator would have returned", fontsize=12.5, color=INK, x=0.06, ha="left", y=0.995)
fig.text(0.06, 0.012, "Real v4 ETH/USDC 0.05% pool swaps (replayed), ETH 2129 to 1817. Strategies, fees and costs are modelled; the sleeper is a synthetic adversary, not data.\n"
         "Incumbent = passive full-range LP. Betting rule: start 1%, cap 20%, freeze after a one-day loss over 10%. Fee on excess not charged.", fontsize=8, color=INK2)
fig.tight_layout(rect=(0.0, 0.045, 1, 0.93))
fig.savefig(out, dpi=170, facecolor=SURF)
print("saved", out)
