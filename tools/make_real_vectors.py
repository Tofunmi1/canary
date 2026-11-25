# builds test/vectors/real/{eth15,btc15}.json from the exchange's public monthly 15-minute candle archive.
# the data is third-party and untrusted: it goes in its own folder and is parsed, never executed.
#   mkdir -p raw && cd raw
#   for sym in ETHUSDT BTCUSDT; do for m in 2025-12 2026-01 ... 2026-10; do
#     curl -s -o $sym-$m.zip https://data.binance.vision/data/spot/monthly/klines/$sym/15m/$sym-15m-$m.zip; done; done
#   python3 -I ../make_real_vectors.py          (run from inside raw/, writes next to the repo's test vectors)
# the 2026 files use MICROSECOND timestamps, older ones milliseconds
import zipfile, glob, io, math, json, statistics, sys

OUT = sys.argv[1] if len(sys.argv) > 1 else "../test/vectors/real"
L = math.log(1.0001)

def load(sym):
    rows = []
    for f in sorted(glob.glob(sym + "-20*.zip")):
        z = zipfile.ZipFile(f)
        for n in z.namelist():
            for line in io.TextIOWrapper(z.open(n)):
                p = line.strip().split(",")
                if len(p) < 9:
                    continue
                rows.append((int(p[0]), float(p[4]), float(p[7])))  # open time, close, quote volume
    rows.sort()
    return rows

for sym, name in (("ETHUSDT", "eth15"), ("BTCUSDT", "btc15")):
    r = load(sym)
    p0 = r[0][1]
    ticks = [round(math.log(x[1] / p0) / L) for x in r]  # relative ticks from the first close
    vols = [x[2] for x in r]
    mult = []
    for i, v in enumerate(vols):
        w = vols[max(0, i - 96):i] or [v]
        med = statistics.median(w)
        m = v / med if med > 0 else 1.0
        mult.append(int(max(0.2, min(5.0, m)) * 100))  # volume vs its trailing day, x100, clamped 0.2..5
    json.dump({"ticks": ticks, "vol": mult}, open(f"{OUT}/{name}.json", "w"))
    print(name, len(r), "bars")
