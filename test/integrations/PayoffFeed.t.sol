// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

import {Test} from "forge-std/Test.sol";
import {console2} from "forge-std/console2.sol";
import {PayoffShares, IRoundFeed} from "../../src/periphery/wrappers/PayoffShares.sol";

// the settlement rule against the REAL chainlink ETH / USD feed, whose round numbers carry a phase in their top bits.
// needs LAB_FORK_URL, skipped without it
contract PayoffFeedTest is Test {
    IRoundFeed constant FEED = IRoundFeed(0x5f4eC3Df9cbd43714FE2740f5E3616155c5b8419);

    function test_onlyTheFirstRealRoundAfterExpirySettles() public {
        string memory url = vm.envOr("LAB_FORK_URL", string(""));
        if (bytes(url).length == 0) return;
        vm.createSelectFork(url, 26_089_600);
        uint256 nowTs = vm.getBlockTimestamp();
        uint256 expiry = nowTs - 1 days;

        // deployed "two days ago" so that its expiry is already behind us
        vm.warp(nowTs - 2 days);
        uint256[] memory prices = new uint256[](2);
        uint256[] memory pays = new uint256[](2);
        (prices[0], prices[1]) = (500e8, 20_000e8);
        pays[1] = 1e18;
        PayoffShares s = new PayoffShares(address(1), address(2), FEED, address(this), expiry, prices, pays);
        vm.warp(nowTs);

        // walk back from the latest round to the first one at or after expiry
        (uint80 r,,,,) = FEED.latestRoundData();
        uint256 steps;
        while (true) {
            (,,, uint256 at,) = FEED.getRoundData(r - 1);
            if (at < expiry) break;
            --r;
            require(++steps < 200, "too far");
        }
        (, int256 answer,, uint256 when,) = FEED.getRoundData(r);

        vm.expectRevert(PayoffShares.WrongRound.selector);
        s.settle(r - 1);
        vm.expectRevert(PayoffShares.WrongRound.selector);
        s.settle(r + 1);
        s.settle(r);
        assertEq(s.settlePayout(), s.payoutAt(uint256(answer)));
        console2.log("rounds walked back / seconds after expiry of the settling round:", steps, when - expiry);
    }
}
