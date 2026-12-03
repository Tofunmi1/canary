#!/bin/sh
# plays recorded market days through the real contracts and writes what the website shows.
#   app/export.sh            the default days
#   app/export.sh 5 7        just those (needs test/lab/data/raw/day<n>.lab.json)
set -e
cd "$(dirname "$0")/.."
mkdir -p app/public/data
[ $# -eq 0 ] && set -- 5 7 3
forge build >/dev/null
for d in "$@"; do
  echo "day $d"
  env -u LAB_FORK_URL EXPORT_DAY="$d" forge test --match-contract '^ExportRun$' --match-test test_export \
    --gas-limit 18446744073709551615 --memory-limit 8589934592 >/dev/null
done
# the list the site reads
python3 -I - <<'PY'
import glob, json
days = []
for f in sorted(glob.glob("app/public/data/day*.jsonl")):
    meta, first, last = None, None, None
    for line in open(f):
        r = json.loads(line)
        if r["t"] == "meta": meta = r
        if r["t"] == "frame":
            first = first or r
            last = r
    days.append({"day": meta["day"], "start": meta["start"], "move": last["price"] / first["price"] - 1})
days.sort(key=lambda d: d["start"], reverse=True)
json.dump(days, open("app/public/data/days.json", "w"))
PY
