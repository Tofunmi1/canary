// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

import {LabTok, LabFeed} from "../base/LabTok.sol";
import {LabMath} from "../base/LabMath.sol";

// shared bits of the outside venues. these are STAND INS, simple on purpose: they price off the lab feed, never run
// out of money, and know exactly one customer, the strategy under test. that last part matters: a venue debt can
// never hide in some helper contract, the lab always sees it when it measures
abstract contract LabVenue {
    address public immutable lab;
    LabFeed public immutable feed;
    LabTok public immutable t0;
    LabTok public immutable t1;
    address public account;
    uint256 public liquidations;
    uint256 public actions; // how often the account did something here. an action costs gas

    error NotYourAccount();
    error Unhealthy();

    constructor(LabFeed f, LabTok a, LabTok b) {
        lab = msg.sender;
        feed = f;
        t0 = a;
        t1 = b;
    }

    modifier onlyAccount() {
        if (msg.sender != account) revert NotYourAccount();
        ++actions;
        _;
    }

    modifier onlyLab() {
        require(msg.sender == lab);
        _;
    }

    function open(address a) external onlyLab {
        account = a;
    }

    // at the true price: for what happens and what its worth
    function _v(uint256 a0, uint256 a1) internal view returns (uint256) {
        return LabMath.in1(a0, a1, feed.truth());
    }

    // at the oracle the strategy can see: for anything it can ask about, so a venue never leaks the true price
    function _o(uint256 a0, uint256 a1) internal view returns (uint256) {
        return LabMath.in1(a0, a1, feed.sqrtP());
    }

    function _tok(bool is0) internal view returns (LabTok) {
        return is0 ? t0 : t1;
    }

    function _pull(bool is0, uint256 a) internal {
        if (a != 0) _tok(is0).transferFrom(msg.sender, address(this), a);
    }

    function _push(bool is0, uint256 a) internal {
        if (a != 0) _tok(is0).transfer(msg.sender, a);
    }
}
