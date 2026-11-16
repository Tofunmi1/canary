import json, time, urllib.request
end = int(time.time()*1000); start = end - 365*86400*1000
rows=[]; t=start
while t < end:
    u=f"https://data-api.binance.vision/api/v3/klines?symbol=ETHUSDT&interval=5m&startTime={t}&limit=1000"
    for k in range(4):
        try:
            d=json.load(urllib.request.urlopen(u,timeout=20)); break
        except Exception as e:
            time.sleep(1); d=None
    if not d: break
    rows+= [(r[0],float(r[4]),float(r[7])) for r in d]   # open time, close, quote volume (USD)
    t = d[-1][0]+300000
json.dump(rows,open('eth5m.json','w'))
print(len(rows), rows[0][0], rows[-1][0])
