// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

import {LabTok, LabFeed} from "../base/LabTok.sol";
import {LabVenue} from "./LabVenue.sol";

// a money market: post collateral, borrow either token (so you can short), or lend out for yield.
// collateral is not lent on, so it can always be taken back while healthy. money LENT for yield can be stuck:
// `withdrawableBps` is how much of it can come out right now
contract LabLend is LabVenue {
    // per asset, index 0 = token0. defaults are round numbers, a replay day sets Aave's real ones from that day
    uint256[2] public ltvBps = [uint256(8000), 8000]; // how much you may borrow against it
    uint256[2] public thresholdBps = [uint256(8000), 8000]; // past this you are liquidated
    uint256 public penaltyBps = 500;
    uint256[2] public borrowAprBps = [uint256(500), 500];
    uint256[2] public supplyAprBps = [uint256(300), 300];
    uint256 public withdrawableBps = 10_000;

    uint256[2] public coll;
    uint256[2] public debt;
    uint256[2] public lent;

    constructor(LabFeed f, LabTok a, LabTok b) LabVenue(f, a, b) {}

    function setRates(uint256[2] calldata borrowApr, uint256[2] calldata supplyApr, uint256 withdrawable) external onlyLab {
        borrowAprBps = borrowApr;
        supplyAprBps = supplyApr;
        withdrawableBps = withdrawable;
    }

    function setRisk(uint256[2] calldata ltv, uint256[2] calldata threshold, uint256 penalty) external onlyLab {
        ltvBps = ltv;
        thresholdBps = threshold;
        penaltyBps = penalty;
    }

    // index 0 = token0, 1 = token1
    function supplyCollateral(bool is0, uint256 a) external onlyAccount {
        _pull(is0, a);
        coll[_i(is0)] += a;
    }

    function withdrawCollateral(bool is0, uint256 a) external onlyAccount {
        coll[_i(is0)] -= a;
        _healthy();
        _push(is0, a);
    }

    function borrow(bool is0, uint256 a) external onlyAccount {
        debt[_i(is0)] += a;
        _healthy();
        _push(is0, a);
    }

    function repay(bool is0, uint256 a) external onlyAccount returns (uint256) {
        uint256 i = _i(is0);
        if (a > debt[i]) a = debt[i];
        _pull(is0, a);
        debt[i] -= a;
        return a;
    }

    function lend(bool is0, uint256 a) external onlyAccount {
        _pull(is0, a);
        lent[_i(is0)] += a;
    }

    function redeem(bool is0, uint256 a) external onlyAccount returns (uint256) {
        uint256 i = _i(is0);
        uint256 max = (lent[i] * withdrawableBps) / 10_000;
        if (a > max) a = max;
        lent[i] -= a;
        _push(is0, a);
        return a;
    }

    function equity() external view onlyLab returns (int256) {
        return int256(_v(coll[0] + lent[0], coll[1] + lent[1])) - int256(_v(debt[0], debt[1]));
    }

    // what you may borrow up to, what gets you liquidated, what you owe. all at the oracle
    function health() public view returns (uint256 limit, uint256 breaking, uint256 owed) {
        for (uint256 i; i < 2; ++i) {
            uint256 v = i == 0 ? _o(coll[0], 0) : _o(0, coll[1]);
            limit += (v * ltvBps[i]) / 10_000;
            breaking += (v * thresholdBps[i]) / 10_000;
        }
        owed = _o(debt[0], debt[1]);
    }

    // time passes: interest, then anyone past the threshold is closed out, all of it (real markets often close
    // only part, so this is the harsher version)
    function step(uint256 secs) external onlyLab {
        for (uint256 i; i < 2; ++i) {
            debt[i] += (debt[i] * borrowAprBps[i] * secs) / (10_000 * 365 days);
            lent[i] += (lent[i] * supplyAprBps[i] * secs) / (10_000 * 365 days);
        }
        (, uint256 breaking, uint256 owed) = health();
        if (owed <= breaking) return;
        ++liquidations;
        uint256 have = _v(coll[0], coll[1]);
        uint256 take = (_v(debt[0], debt[1]) * (10_000 + penaltyBps)) / 10_000;
        coll[0] = 0;
        coll[1] = have > take ? have - take : 0;
        debt[0] = 0;
        debt[1] = 0;
    }

    function _i(bool is0) private pure returns (uint256) {
        return is0 ? 0 : 1;
    }

    function _healthy() private view {
        (uint256 limit,, uint256 owed) = health();
        if (owed > limit) revert Unhealthy();
    }
}
