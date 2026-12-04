"""Out-of-sample stability inside one window: select winners on one half, score them on the other.
usage: python3 -I stability.py sum_*_s5.json   (volatile pools; truth = continuous hedge; orc = oracle judge 0.5%/1h)"""
import sys, json
import numpy as np
def ts(x): return x.mean() / x.std(ddof=1) * np.sqrt(len(x)) if len(x) > 2 and x.std() > 0 else 0.0
rows = []
for f in sys.argv[1:]:
    d = json.load(open(f)); tag = f.split('sum_')[-1][:-8]; n = None
    for nm, v in d['strategies'].items():
        tr = np.array(v['trd']); o = np.array(v['orc_0.005_3600.0']['d']); n = len(tr); h = n // 2
        rows.append(dict(pool=tag, nm=nm, tr1=tr[:h], tr2=tr[h:], o1=o[:h], o2=o[h:], raw1=np.array(v['rawd'])[:h], raw2=np.array(v['rawd'])[h:], h=h, n=n))
apr = lambda x, days: x.sum() / days * 365 * 100
print(f"{len(rows)} strategy runs over {len(set(r['pool'] for r in rows))} pools; halves of about {rows[0]['h']} days\n")
for lab, key in (("truth (continuous hedge)", ('tr1', 'tr2')), ("oracle judge 0.5%/1h", ('o1', 'o2'))):
    a, b = key
    for sel_name, (s1, s2) in (("select on first half, score on second", (a, b)), ("select on second half, score on first", (b, a))):
        sel = [r for r in rows if r[s1].sum() > 0 and ts(r[s1]) >= 2]
        allr = rows
        hit = [r for r in sel if r[s2].sum() > 0]; hit2 = [r for r in sel if r[s2].sum() > 0 and ts(r[s2]) >= 2]
        base = np.mean([r[s2].sum() > 0 for r in allr])
        print(f"{lab:26s} {sel_name}: {len(sel):3d} selected | positive out of sample {len(hit):3d} ({len(hit)/max(len(sel),1)*100:.0f}%; all strategies {base*100:.0f}%) | t>=2 out of sample {len(hit2):3d} | mean OOS APR of selected {np.mean([apr(r[s2], len(r[s2])) for r in sel]) if sel else float('nan'):+.1f}%  (all {np.mean([apr(r[s2], len(r[s2])) for r in allr]):+.1f}%)")
print("\nper family (select on first half by truth t>=2, score second half by truth):")
fam = {}
for r in rows:
    k = r['nm'].split()[0]; fam.setdefault(k, []).append(r)
for k, L in sorted(fam.items()):
    sel = [r for r in L if r['tr1'].sum() > 0 and ts(r['tr1']) >= 2]
    if sel: print(f"  {k:10s} selected {len(sel):3d}  positive OOS {sum(r['tr2'].sum() > 0 for r in sel):3d}  mean OOS APR {np.mean([apr(r['tr2'], len(r['tr2'])) for r in sel]):+6.1f}%")
