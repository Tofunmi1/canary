"""Binance 1s kline zips -> one npz (t: int64 close-time seconds, c: float64 close). usage: python3 -I parse1s_np.py DIR OUT.npz
The zips are untrusted downloads: read as data only (zipfile + csv), nothing executed."""
import sys, zipfile, glob, io, csv
import numpy as np
ts = []; cs = []
for f in sorted(glob.glob(sys.argv[1] + '/*.zip')):
    z = zipfile.ZipFile(f)
    for n in z.namelist():
        t = []; c = []
        for r in csv.reader(io.TextIOWrapper(z.open(n))):
            v = int(r[0]); t.append(v // 1_000_000 if v > 1e14 else v // 1000); c.append(float(r[4]))
        ts.append(np.array(t, np.int64) + 1); cs.append(np.array(c))   # +1: close time of a 1s candle
t = np.concatenate(ts); c = np.concatenate(cs); o = np.argsort(t, kind='stable'); t, c = t[o], c[o]
gaps = np.diff(t); print(f"{len(t)} seconds, {t[0]} .. {t[-1]}, missing seconds {int((gaps - 1).clip(0).sum())}, longest gap {gaps.max()}s")
np.savez(sys.argv[2], t=t, c=c)
