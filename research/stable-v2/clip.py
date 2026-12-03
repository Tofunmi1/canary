import score_run as S
bp = 1e-4
for b in (0.005, 0.001, 0.0003):
    S.B = b
    print("clip B =", b)
    for name, parts in [("static +-10bp", [(1.0, 10 * bp)]), ("LADDER", [(0.5, 3 * bp), (0.3, 10 * bp), (0.2, 50 * bp)])]:
        r = S.epochs(parts, 1.0)
        print(f"  {name:14s} final record {r[-1][1]:.2f}")
