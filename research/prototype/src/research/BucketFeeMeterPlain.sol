// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

import {IPoolManager} from "v4-core/interfaces/IPoolManager.sol";
import {PoolId} from "v4-core/types/PoolId.sol";
import {StateLibrary} from "v4-core/libraries/StateLibrary.sol";
import {TickBitmap} from "v4-core/libraries/TickBitmap.sol";
import {BitMath} from "v4-core/libraries/BitMath.sol";
import {TickMath} from "v4-core/libraries/TickMath.sol";
import {FullMath} from "v4-core/libraries/FullMath.sol";

/// @title BucketFeeMeterPlain (research: gas baseline)
/// @notice The lean BucketFeeMeter (blocked layout, no block sums, no capacity layer) with the same algorithm, written
/// in plain Solidity: the storage layer is a mapping of a two-field struct the compiler packs into one slot, with
/// unchecked uint128 arithmetic for the wrapping lanes. No inline assembly. Exists only to measure what assembly buys.
library BucketFeeMeterPlain {
    using StateLibrary for IPoolManager;

    struct Lanes {
        uint128 g0;
        uint128 g1;
    }

    struct Grid {
        IPoolManager manager;
        PoolId id;
        int24 spacing;
        int24 origin;
        int24 width;
        uint256 n;
    }

    struct Swap {
        uint160 sA;
        int24 tA;
        uint160 sB;
        int24 tB;
        bool zeroForOne;
        uint256 exactX96;
        uint128 liqStart;
    }

    struct Walk {
        uint256[] bk;
        uint256[] wt;
        uint256 total;
        uint256 n;
        uint256 maxSeg;
        uint256 maxSteps;
    }

    struct Cursor {
        uint160 x;
        int24 tick;
        uint256 b;
        uint128 L;
        uint160 edge;
        int16 wordPos;
        uint256 word;
        bool haveWord;
        int24 nTick;
        bool nInit;
        uint160 nX;
        bool haveNext;
    }

    // ------------------------------------------------------------------ storage layer (the part assembly replaces)
    function add(mapping(uint256 => Lanes) storage m, uint256 b, uint256 v0, uint256 v1) internal {
        if (v0 == 0 && v1 == 0) return;
        Lanes storage l = m[b];
        unchecked {
            // forge-lint: disable-next-line(unsafe-typecast)
            l.g0 += uint128(v0); // wraps mod 2^128 like the assembly lanes
            // forge-lint: disable-next-line(unsafe-typecast)
            l.g1 += uint128(v1);
        }
    }

    function range(mapping(uint256 => Lanes) storage m, uint256 lo, uint256 hi)
        internal
        view
        returns (uint256 g0, uint256 g1)
    {
        uint128 a0;
        uint128 a1;
        unchecked {
            for (uint256 i = lo; i <= hi; ++i) {
                Lanes storage l = m[i];
                a0 += l.g0;
                a1 += l.g1;
            }
        }
        return (a0, a1);
    }

    // ------------------------------------------------------------------ grid (same as BucketFeeMeter)
    function bucketOf(Grid memory g, int24 tick) internal pure returns (uint256) {
        int256 d = int256(tick) - int256(g.origin);
        if (d < 0) return 0;
        // forge-lint: disable-next-line(unsafe-typecast)
        uint256 b = uint256(d) / uint256(int256(g.width));
        return b >= g.n ? g.n - 1 : b;
    }

    function lowerSqrt(Grid memory g, uint256 b) internal pure returns (uint160) {
        // forge-lint: disable-next-line(unsafe-typecast)
        int256 t = int256(g.origin) + int256(b) * int256(g.width);
        if (t < TickMath.MIN_TICK) t = TickMath.MIN_TICK;
        if (t > TickMath.MAX_TICK) t = TickMath.MAX_TICK;
        // forge-lint: disable-next-line(unsafe-typecast)
        return TickMath.getSqrtPriceAtTick(int24(t));
    }

    function _addSide(mapping(uint256 => Lanes) storage m, uint256 b, uint256 v, bool token0) private {
        if (token0) add(m, b, v, 0);
        else add(m, b, 0, v);
    }

    // ------------------------------------------------------------------ swap attribution (same algorithm)
    function recordSwap(mapping(uint256 => Lanes) storage m, Grid memory g, Swap memory sw, uint256 maxSeg, uint256 maxSteps)
        internal
    {
        uint256 exact = sw.exactX96 & type(uint128).max;
        if (exact == 0) return;
        uint256 bA = bucketOf(g, sw.tA);
        if (bA == bucketOf(g, sw.tB) || sw.sA == sw.sB) {
            _addSide(m, bA, exact, sw.zeroForOne);
            return;
        }
        uint256 bB = bucketOf(g, sw.tB);
        uint256 slots = (bB > bA ? bB - bA : bA - bB) + 1;
        if (slots > maxSeg) slots = maxSeg;
        Walk memory w;
        w.bk = new uint256[](slots);
        w.wt = new uint256[](slots);
        w.maxSeg = slots;
        w.maxSteps = maxSteps;
        w.bk[0] = bA;
        w.n = 1;
        _walk(g, sw, w);
        if (w.total == 0) {
            _addSide(m, bA, exact, sw.zeroForOne);
            return;
        }
        uint256 given;
        for (uint256 i; i < w.n; ++i) {
            uint256 part = i + 1 == w.n ? exact - given : FullMath.mulDiv(exact, w.wt[i], w.total);
            given += part;
            _addSide(m, w.bk[i], part, sw.zeroForOne);
        }
    }

    function _walk(Grid memory g, Swap memory sw, Walk memory w) private view {
        Cursor memory c;
        c.x = sw.sA;
        c.tick = sw.tA;
        c.b = w.bk[0];
        c.L = sw.liqStart;
        c.edge = _edge(g, c.b, sw.zeroForOne, sw.sB);
        for (uint256 steps; ; ++steps) {
            if (!c.haveNext) {
                (c.nTick, c.nInit) = _nextTick(g, c, sw.zeroForOne);
                c.haveNext = true;
                c.nX = 0;
            }
            (int24 tNext, bool init) = (c.nTick, c.nInit);
            if (c.L == 0 && steps + 1 < w.maxSteps) {
                if (!init) {
                    if (sw.zeroForOne ? tNext <= sw.tB : tNext > sw.tB) break;
                    c.tick = sw.zeroForOne ? tNext - 1 : tNext;
                    c.haveNext = false;
                    continue;
                }
                uint160 xI = _nextX(c);
                if (sw.zeroForOne ? xI <= sw.sB : xI >= sw.sB) break;
                c.x = xI;
                _crossTick(g, c, tNext, true, sw.zeroForOne);
                _jumpBucket(g, w, c, sw.zeroForOne, sw.sB);
                continue;
            }
            uint160 xT = _nextX(c);
            uint160 xt = sw.zeroForOne ? _max(sw.sB, _max(xT, c.edge)) : _min(sw.sB, _min(xT, c.edge));
            if (steps + 1 >= w.maxSteps) xt = sw.sB;
            _accrue(w, c, xt, sw.zeroForOne);
            c.x = xt;
            if (xt == sw.sB) break;
            if (xt == xT) _crossTick(g, c, tNext, init, sw.zeroForOne);
            if (xt == c.edge) _crossEdge(g, w, c, sw.zeroForOne, sw.sB);
        }
    }

    function _jumpBucket(Grid memory g, Walk memory w, Cursor memory c, bool down, uint160 end) private pure {
        uint256 nb = bucketOf(g, c.tick);
        if (nb == c.b) return;
        c.b = nb;
        if (w.wt[w.n - 1] == 0) {
            w.bk[w.n - 1] = nb;
        } else if (w.n == w.maxSeg) {
            c.edge = end;
            return;
        } else {
            w.bk[w.n] = nb;
            ++w.n;
        }
        c.edge = _edge(g, nb, down, end);
    }

    function _crossTick(Grid memory g, Cursor memory c, int24 tNext, bool init, bool down) private view {
        if (init) {
            (, int128 net) = g.manager.getTickLiquidity(g.id, tNext);
            int256 L = down ? int256(uint256(c.L)) - net : int256(uint256(c.L)) + net;
            // forge-lint: disable-next-line(unsafe-typecast)
            c.L = L <= 0 ? 0 : uint128(uint256(L));
        }
        c.tick = down ? tNext - 1 : tNext;
        c.haveNext = false;
    }

    function _crossEdge(Grid memory g, Walk memory w, Cursor memory c, bool down, uint160 end) private pure {
        c.b = down ? c.b - 1 : c.b + 1;
        if (w.wt[w.n - 1] == 0) {
            w.bk[w.n - 1] = c.b;
            c.edge = _edge(g, c.b, down, end);
        } else if (w.n == w.maxSeg) {
            c.edge = end;
        } else {
            w.bk[w.n] = c.b;
            ++w.n;
            c.edge = _edge(g, c.b, down, end);
        }
    }

    function _accrue(Walk memory w, Cursor memory c, uint160 to, bool token0) private pure {
        if (c.L == 0 || to == c.x) return;
        uint256 inPerL = _inPerL(c.x, to, token0);
        w.wt[w.n - 1] += inPerL;
        w.total += inPerL;
    }

    function _edge(Grid memory g, uint256 b, bool down, uint160 end) private pure returns (uint160) {
        if (down) return b == 0 ? end : lowerSqrt(g, b);
        return b + 1 >= g.n ? end : lowerSqrt(g, b + 1);
    }

    function _nextTick(Grid memory g, Cursor memory c, bool lte) private view returns (int24 next, bool init) {
        int24 sp = g.spacing;
        int24 compressed = TickBitmap.compress(c.tick, sp);
        unchecked {
            if (lte) {
                (int16 wordPos, uint8 bitPos) = TickBitmap.position(compressed);
                uint256 masked = _word(g, c, wordPos) & (type(uint256).max >> (uint256(type(uint8).max) - bitPos));
                init = masked != 0;
                next = init
                    ? (compressed - int24(uint24(bitPos - BitMath.mostSignificantBit(masked)))) * sp
                    : (compressed - int24(uint24(bitPos))) * sp;
            } else {
                (int16 wordPos, uint8 bitPos) = TickBitmap.position(++compressed);
                uint256 masked = _word(g, c, wordPos) & ~((uint256(1) << bitPos) - 1);
                init = masked != 0;
                next = init
                    ? (compressed + int24(uint24(BitMath.leastSignificantBit(masked) - bitPos))) * sp
                    : (compressed + int24(uint24(type(uint8).max - bitPos))) * sp;
            }
        }
        if (next < TickMath.MIN_TICK) next = TickMath.MIN_TICK;
        else if (next > TickMath.MAX_TICK) next = TickMath.MAX_TICK;
    }

    function _word(Grid memory g, Cursor memory c, int16 wordPos) private view returns (uint256) {
        if (!c.haveWord || c.wordPos != wordPos) {
            c.word = g.manager.getTickBitmap(g.id, wordPos);
            c.wordPos = wordPos;
            c.haveWord = true;
        }
        return c.word;
    }

    function _nextX(Cursor memory c) private pure returns (uint160) {
        if (c.nX == 0) c.nX = TickMath.getSqrtPriceAtTick(c.nTick);
        return c.nX;
    }

    function _inPerL(uint160 x0, uint160 x1, bool token0) private pure returns (uint256) {
        (uint160 lo, uint160 hi) = x0 < x1 ? (x0, x1) : (x1, x0);
        if (hi == lo) return 0;
        return token0 ? FullMath.mulDiv(FullMath.mulDiv(hi - lo, 1 << 96, lo), 1 << 96, hi) : hi - lo;
    }

    function _max(uint160 a, uint160 b) private pure returns (uint160) {
        return a > b ? a : b;
    }

    function _min(uint160 a, uint160 b) private pure returns (uint160) {
        return a < b ? a : b;
    }
}
