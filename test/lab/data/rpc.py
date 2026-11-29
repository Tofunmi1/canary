"""tiny json-rpc client. reads the url from the environment and never prints or stores it"""
import json, os, time, urllib.request, urllib.error

NAMES = ("MAINNET_RPC_URL", "ETH_RPC_URL", "MAINNET_RPC", "RPC_URL_MAINNET")


class RpcError(Exception):
    pass


def _urls():
    got = [(n, os.environ[n]) for n in NAMES if os.environ.get(n, "").startswith("http")]
    if not got:
        raise SystemExit("set one of " + ", ".join(NAMES))
    return got


NAME, URL = _urls()[int(os.environ.get("LAB_RPC_PICK", "0"))]


def _scrub(s):
    return s.replace(URL, "<rpc>")


# alchemy's free tier only hands out 10 blocks of logs at a time. logs come from a public endpoint (no key) and
# fetch.py checks samples of them against yours
LOGS_URL = os.environ.get("LAB_LOGS_URL", "https://rpc.mevblocker.io")


def batch(calls, tries=6, url=None):
    url = url or URL
    """calls: [(method, params)] -> results in order"""
    body = json.dumps([{"jsonrpc": "2.0", "id": i, "method": m, "params": p} for i, (m, p) in enumerate(calls)]).encode()
    wait = 1.0
    for attempt in range(tries):
        try:
            req = urllib.request.Request(url, body, {"content-type": "application/json", "user-agent": "lab-replay"})
            with urllib.request.urlopen(req, timeout=60) as r:
                out = json.loads(r.read())
            if isinstance(out, dict):
                raise RpcError(_scrub(json.dumps(out.get("error", out)))[:300])
            out.sort(key=lambda x: x["id"])
            bad = [x["error"] for x in out if "error" in x]
            if bad:
                raise RpcError(_scrub(json.dumps(bad[0]))[:300])
            return [x["result"] for x in out]
        except RpcError as e:
            if attempt + 1 == tries or not any(w in str(e).lower() for w in ("rate", "limit exceeded", "capacity", "429", "timeout")):
                raise
        except urllib.error.HTTPError as e:
            text = _scrub(e.read().decode(errors="replace"))[:300]
            if attempt + 1 == tries or e.code not in (429, 500, 502, 503):
                raise RpcError(f"http {e.code} {text}") from None
        except Exception as e:  # network trouble. dont let the url into a traceback
            if attempt + 1 == tries:
                raise RpcError(_scrub(repr(e))[:300]) from None
        time.sleep(wait)
        wait *= 2


def call(method, params, url=None):
    return batch([(method, params)], url=url)[0]
