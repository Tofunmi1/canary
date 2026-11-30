// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

import {FullMath} from "v4-core/libraries/FullMath.sol";
import {LabTok, LabFeed} from "../base/LabTok.sol";
import {LabVenue} from "./LabVenue.sol";

// a perp on token0, margined and quoted in token1. fills at the feed price with a fee, charges funding every bar.
// delayBars > 0 = the venue is asynchronous: an order fills at the price some bars LATER, like a real offchain venue
contract LabPerp is LabVenue {
    uint256 public constant FEE_BPS = 5;
    uint256 public constant INITIAL_BPS = 1000; // 10x max
    uint256 public constant MAINTENANCE_BPS = 500;
    int256 public fundingAprBps = 1000; // positive: longs pay shorts
    uint256 public delayBars;

    int256 public margin; // token1
    int256 public size; // token0 units, + long
    int256 public cost; // token1 paid for the size held
    int256 public pending;
    uint256 private waited;
    uint256 public rejected; // delayed orders that no longer had the margin when they got there

    constructor(LabFeed f, LabTok a, LabTok b) LabVenue(f, a, b) {}

    function configure(int256 funding, uint256 delay) external onlyLab {
        (fundingAprBps, delayBars) = (funding, delay);
    }

    function deposit(uint256 a) external onlyAccount {
        _pull(false, a);
        margin += int256(a);
    }

    function withdraw(uint256 a) external onlyAccount {
        margin -= int256(a);
        _healthy();
        _push(false, a);
    }

    // + buys, - sells. with a delay it only queues
    function trade(int256 delta) external onlyAccount {
        if (delayBars == 0) {
            int256 was = size;
            _fill(delta);
            if (_grew(was)) _healthy();
        } else {
            if (pending == 0) waited = 0;
            pending += delta;
        }
    }

    function equity() external view onlyLab returns (int256) {
        return _equity();
    }

    function _equity() private view returns (int256) {
        return margin + _worth(size) - cost;
    }

    function step(uint256 secs) external onlyLab {
        if (size != 0) margin -= (_worth(size) * fundingAprBps * int256(secs)) / int256(10_000 * 365 days);
        if (pending != 0 && ++waited >= delayBars) {
            int256 d = pending;
            pending = 0;
            (int256 m, int256 s, int256 c) = (margin, size, cost);
            _fill(d);
            if (_grew(s) && !_covered()) {
                (margin, size, cost) = (m, s, c);
                ++rejected;
            }
        }
        if (size != 0 && _equity() < int256((_abs(_worth(size)) * MAINTENANCE_BPS) / 10_000)) {
            ++liquidations;
            (margin, size, cost) = (0, 0, 0);
        }
    }

    function _fill(int256 d) private {
        int256 w = _worth(d);
        margin -= int256((_abs(w) * FEE_BPS) / 10_000);
        size += d;
        cost += w;
        if (size == 0) {
            margin -= cost;
            cost = 0;
        }
    }

    function _worth(int256 s) private view returns (int256) {
        uint256 v = _v(_abs(s), 0);
        return s < 0 ? -int256(v) : int256(v);
    }

    function _abs(int256 x) private pure returns (uint256) {
        return uint256(x < 0 ? -x : x);
    }

    // the margin rule only bites when a position gets bigger or flips. making it smaller is always allowed
    function _grew(int256 was) private view returns (bool) {
        return _abs(size) > _abs(was) || (size > 0 && was < 0) || (size < 0 && was > 0);
    }

    function _covered() private view returns (bool) {
        return _equity() >= int256((_abs(_worth(size)) * INITIAL_BPS) / 10_000);
    }

    function _healthy() private view {
        if (!_covered()) revert Unhealthy();
    }
}
