// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.28;

import {IToken} from "../interfaces/IToken.sol";
import {ExactTransfer} from "../libraries/ExactTransfer.sol";
import {OptionMath} from "./OptionMath.sol";
import {Series, NotAuthorized, InvalidPhase, InexactFunding, InsufficientLots} from "./BookTypes.sol";

/// @notice One immutable asset vault per series. Only an existing long can be resold.
/// Written collateral cannot be withdrawn, rehypothecated or netted before expiry.
contract OptionReserve {
    struct Position {
        uint64 longs;
        uint64 shorts;
        bool longPaid;
        bool shortPaid;
    }

    address public immutable clearing;
    IToken public immutable asset;
    uint64 public immutable expiry;
    uint64 public immutable strike;
    bool public immutable isCall;
    uint64 public totalLots;
    uint64 public redeemedLong;
    uint64 public redeemedShort;
    uint128 public outstanding;
    bool public fixedPrice;
    uint128 public fixing;
    uint128 public longPool;
    mapping(address => Position) public position;
    // Preserve the exact transfer after claimable() becomes zero. A holder's
    // final share can differ from a per-account estimate by one atom.
    mapping(address => uint128) public longReceived;
    mapping(address => uint128) public shortReceived;

    modifier authorized() {
        if (msg.sender != clearing) revert NotAuthorized();
        _;
    }

    constructor(IToken token, Series memory s) {
        clearing = msg.sender;
        asset = token;
        expiry = s.expiry;
        strike = s.strike;
        isCall = s.isCall;
    }

    function terms() public view returns (Series memory) {
        return Series(expiry, strike, isCall);
    }

    function issue(address buyer, address writer, uint32 lots, uint256 priorBalance) external authorized {
        if (block.timestamp >= expiry || fixedPrice || buyer == writer || lots == 0) revert InvalidPhase();
        uint128 amount = OptionMath.collateral(terms(), lots);
        if (priorBalance < outstanding || asset.balanceOf(address(this)) != priorBalance + amount) {
            revert InexactFunding();
        }
        totalLots += lots;
        outstanding += amount;
        position[buyer].longs += lots;
        position[writer].shorts += lots;
    }

    function sell(address seller, address buyer, uint32 lots) external authorized {
        if (block.timestamp >= expiry || fixedPrice || buyer == seller || lots == 0) revert InvalidPhase();
        if (position[seller].longs < lots) revert InsufficientLots();
        position[seller].longs -= lots;
        position[buyer].longs += lots;
    }

    function allocate(uint128 price) external authorized {
        if (block.timestamp < expiry || fixedPrice || totalLots == 0) revert InvalidPhase();
        longPool = OptionMath.payout(terms(), totalLots, price);
        if (longPool > outstanding || asset.balanceOf(address(this)) < outstanding) revert InexactFunding();
        fixing = price;
        fixedPrice = true;
    }

    /// @notice Optional estimate before payment. One atom may move with redemption order.
    function claimable(address account, bool longSide) public view returns (uint64 lots, uint128 due) {
        if (!fixedPrice) return (0, 0);
        Position storage p = position[account];
        if (longSide) {
            if (p.longPaid) return (0, 0);
            lots = p.longs;
            due = OptionMath.share(longPool, totalLots, redeemedLong, lots);
        } else {
            if (p.shortPaid) return (0, 0);
            lots = p.shorts;
            uint128 residual = OptionMath.collateral(terms(), totalLots) - longPool;
            due = OptionMath.share(residual, totalLots, redeemedShort, lots);
        }
    }

    function pay(address account, bool longSide) external authorized returns (uint128 due) {
        uint64 lots;
        (lots, due) = claimable(account, longSide);
        if (lots == 0) revert InvalidPhase();
        if (asset.balanceOf(address(this)) < outstanding) revert InexactFunding();
        if (longSide) {
            position[account].longPaid = true;
            longReceived[account] = due;
            redeemedLong += lots;
        } else {
            position[account].shortPaid = true;
            shortReceived[account] = due;
            redeemedShort += lots;
        }
        outstanding -= due;
        ExactTransfer.move(asset, address(this), account, due);
    }
}
