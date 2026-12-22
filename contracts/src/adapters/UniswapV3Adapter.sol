// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.28;

import {IPositionManager, IFactory, IPool} from "../interfaces/IUniswapV3.sol";
import {ITermMarket} from "../interfaces/ITermMarket.sol";
import {EventsLib} from "../libraries/EventsLib.sol";

/// @dev Internal so the immutable market is both the NFT operator and the signed adapter.
/// Only this module invokes the position manager. Principal never passes through the router.
library UniswapV3Adapter {
    struct Inventory {
        uint128 liquidity;
        uint128 baseOwed;
        uint128 quoteOwed;
    }

    function inspect(IPositionManager manager, address base, address cash, uint256 tokenId)
        internal
        view
        returns (address owner, uint128 available, bool quoteOnly, bool approved)
    {
        owner = manager.ownerOf(tokenId);
        (,, address a, address b, uint24 fee, int24 lower, int24 upper, uint128 liq,,,,) = manager.positions(tokenId);
        bool first = cash < base;
        if (a != (first ? cash : base) || b != (first ? base : cash) || lower >= upper) {
            revert ITermMarket.Ineligible();
        }
        address pool = IFactory(manager.factory()).getPool(a, b, fee);
        if (pool.code.length == 0) revert ITermMarket.Ineligible();
        (, int24 tick,,,,,) = IPool(pool).slot0();
        return (
            owner,
            liq,
            first ? tick < lower : tick >= upper,
            manager.getApproved(tokenId) == address(this) || manager.isApprovedForAll(owner, address(this))
        );
    }

    function inventory(IPositionManager manager, uint256 tokenId, bool first) private view returns (Inventory memory) {
        (,,,,,,, uint128 liquidity,,, uint128 x, uint128 y) = manager.positions(tokenId);
        return Inventory(liquidity, first ? y : x, first ? x : y);
    }

    function convert(IPositionManager manager, bool first, ITermMarket.Order storage o, uint256 id, address vault)
        internal
    {
        Inventory memory prior = inventory(manager, o.tokenId, first);
        uint128 r = o.reserve;
        (uint256 x, uint256 y) = manager.decreaseLiquidity(
            IPositionManager.DecreaseLiquidityParams(o.tokenId, o.liquidity, first ? r : 0, first ? 0 : r, o.deadline)
        );
        uint256 principal = first ? x : y;
        if (principal < r || (first ? y : x) != 0 || principal > type(uint128).max - prior.quoteOwed) {
            revert ITermMarket.Ineligible();
        }
        (x, y) = manager.collect(IPositionManager.CollectParams(o.tokenId, vault, first ? r : 0, first ? 0 : r));
        if (x != (first ? r : 0) || y != (first ? 0 : r)) revert ITermMarket.TransferMismatch();

        // Historical claims and excess principal must remain on the writer's NFT. New
        // fee accrual can only increase these floors. The vault checks its own delta.
        Inventory memory after_ = inventory(manager, o.tokenId, first);
        if (
            manager.ownerOf(o.tokenId) != o.writer || after_.liquidity != prior.liquidity - o.liquidity
                || after_.baseOwed < prior.baseOwed || after_.quoteOwed < prior.quoteOwed + principal - r
        ) {
            revert ITermMarket.TransferMismatch();
        }
        emit EventsLib.Converted(
            id, vault, principal, prior.baseOwed, prior.quoteOwed, after_.liquidity, after_.baseOwed, after_.quoteOwed
        );
    }
}
