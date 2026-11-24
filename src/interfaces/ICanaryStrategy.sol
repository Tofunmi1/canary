// SPDX-License-Identifier: MIT
pragma solidity ^0.8.38;

// a strategy is any contract. the hook calls it inside a session, and while it runs it may call hook.lp, hook.swap
// hook.inventory and hook.positionLimit as often and in whatever order it likes. the hook only looks at how the
// sleeve ends up.
// `caller` is whoever started the session: ANYONE can call hook.run, so the strategy decides who it listens to.
// check msg.sender is the hook too
interface ICanaryStrategy {
    function onSession(uint32 id, address caller, bytes calldata data) external;
}
