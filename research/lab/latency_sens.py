import latency_sweep as L, math, statistics as st
hs=[x*1e-4 for x in (0.5,1,2,3,5,8)]; ss=[0.1,0.3,1.0,3.0]
def run(cap):
    # patch flow cap
    src=open('latency_sweep.py').read().replace("min(3.0,", f"min({cap},")
    ns={}; exec(compile(src.replace('if __name__ == "__main__":','if False:'),'x','exec'),ns)
    out={}
    for sig in (0.5,1.0):
        pb=ns['best_over']("passive",sig,hs,ss)
        row={"passive":pb}
        for a in (0.2,3,12): row[a]=ns['best_over']("curator",sig,hs,ss,a=a)
        out[sig]=row
    return out
for cap in (1.0,3.0):
    o=run(cap)
    print(f"\n--- flow multiplier cap {cap}x (1.0 = tighter spreads attract NO extra flow) ---")
    for sig,row in o.items():
        p=row["passive"]
        print(f" vol {int(sig*100)}%: passive best {p[0]:7.2f} (fee {p[1]*1e4:.1f}bp,s={p[2]}) | " + " | ".join(f"a={a}s {row[a][0]:7.2f} (h {row[a][1]*1e4:.1f}bp,s={row[a][2]}, {row[a][0]-p[0]:+.1f})" for a in (0.2,3,12)))
