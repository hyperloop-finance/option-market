// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.28;

import {IPositionManager, IFactory, IPool} from "../interfaces/IUniswapV3.sol";
import {InvalidSource, NotAuthorized, InexactFunding, Request} from "./BookTypes.sol";
import {OptionMath} from "./OptionMath.sol";

/// @dev All V3 operations execute at the book address, the only NFT approval target.
/// The collateral token can be either pool token, independently of call/put type.
abstract contract V3Source {
    IPositionManager public immutable manager;
    address public immutable underlying;
    address internal immutable cash;

    struct Inventory {
        address owner;
        uint128 liquidity;
        uint128 owed;
        uint128 otherOwed;
        bool first;
        bool single;
        bool approved;
    }

    event Withdrawn(
        bytes32 indexed key,
        uint256 indexed tokenId,
        address indexed vault,
        uint128 removed,
        uint128 reserve,
        uint128 surplus,
        uint128 owed,
        uint128 otherOwed
    );
    error Measured(uint256 principal);

    constructor(IPositionManager npm, address btc, address usd) {
        manager = npm;
        underlying = btc;
        cash = usd;
    }

    function inspect(uint256 tokenId, bool isCall) public view returns (Inventory memory inv) {
        inv.owner = manager.ownerOf(tokenId);
        (,, address a, address b, uint24 fee, int24 lower, int24 upper, uint128 liquidity,,, uint128 x, uint128 y) =
            manager.positions(tokenId);
        if (a >= b || lower >= upper || !((a == cash && b == underlying) || (b == cash && a == underlying))) {
            revert InvalidSource();
        }
        address pool = IFactory(manager.factory()).getPool(a, b, fee);
        if (pool.code.length == 0) revert InvalidSource();
        (, int24 tick,,,,,) = IPool(pool).slot0();
        inv.first = a == (isCall ? underlying : cash);
        inv.single = inv.first ? tick < lower : tick >= upper;
        inv.approved =
            manager.getApproved(tokenId) == address(this) || manager.isApprovedForAll(inv.owner, address(this));
        inv.liquidity = liquidity;
        inv.owed = inv.first ? x : y;
        inv.otherOwed = inv.first ? y : x;
    }

    function _source(Request memory r, address owner, uint32 lots) internal view returns (Inventory memory inv) {
        inv = inspect(r.tokenId, r.series.isCall);
        if (!inv.single || !inv.approved || inv.owner != owner || uint256(r.liquidityPerLot) * lots > inv.liquidity) {
            revert InvalidSource();
        }
    }

    /// @dev Reverting probe verifies exact V3 rounding at the smallest fill.
    /// No positions or balances change. The caller checks the revert selector.
    function measure(uint256 tokenId, uint128 units, bool first) external {
        if (msg.sender != address(this)) revert NotAuthorized();
        (uint256 a, uint256 b) =
            manager.decreaseLiquidity(IPositionManager.DecreaseLiquidityParams(tokenId, units, 0, 0, block.timestamp));
        if ((first ? b : a) != 0) revert InvalidSource();
        revert Measured(first ? a : b);
    }

    function _validateLot(Request memory r, address owner) internal {
        Inventory memory inv = _source(r, owner, r.lots);
        try this.measure(r.tokenId, r.liquidityPerLot, inv.first) {
            revert InvalidSource();
        } catch (bytes memory result) {
            if (result.length != 36 || bytes4(result) != Measured.selector) revert InvalidSource();
            uint256 amount;
            assembly ("memory-safe") { amount := mload(add(result, 36)) }
            if (amount < OptionMath.collateral(r.series, 1) || amount > (type(uint128).max - inv.owed) / r.lots) {
                revert InvalidSource();
            }
        }
    }

    function _withdraw(Request memory r, address owner, uint32 lots, address vault) internal {
        Inventory memory prior = _source(r, owner, lots);
        bool first = prior.first;
        uint128 needed = OptionMath.collateral(r.series, lots);
        uint128 removed = r.liquidityPerLot * lots;
        (uint256 a, uint256 b) = manager.decreaseLiquidity(
            IPositionManager.DecreaseLiquidityParams(
                r.tokenId, removed, first ? needed : 0, first ? 0 : needed, r.deadline
            )
        );
        uint256 principal = first ? a : b;
        if ((first ? b : a) != 0 || principal < needed || principal > type(uint128).max - prior.owed) {
            revert InvalidSource();
        }
        (a, b) =
            manager.collect(IPositionManager.CollectParams(r.tokenId, vault, first ? needed : 0, first ? 0 : needed));
        if ((first ? b : a) != 0 || (first ? a : b) != needed) revert InexactFunding();
        Inventory memory after_ = inspect(r.tokenId, r.series.isCall);
        uint128 surplus = uint128(principal) - needed;
        if (
            after_.owner != owner || after_.liquidity != prior.liquidity - removed || after_.owed < prior.owed + surplus
                || after_.otherOwed < prior.otherOwed
        ) revert InexactFunding();
        emit Withdrawn(
            OptionMath.key(r.series), r.tokenId, vault, removed, needed, surplus, after_.owed, after_.otherOwed
        );
    }
}
