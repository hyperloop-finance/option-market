// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.28;

import {IToken} from "../interfaces/IToken.sol";
import {ITermSettlement} from "../interfaces/ITermSettlement.sol";
import {ISeriesVault} from "../interfaces/ISeriesVault.sol";
import {ITermMarket} from "../interfaces/ITermMarket.sol";
import {PutMath} from "../libraries/PutMath.sol";
import {ExactTransfer} from "../libraries/ExactTransfer.sol";

/// @notice Immutable cash waterfall. A new vault is deployed for every accepted order.
/// @dev No token allowances, rescue paths, admin keys, arbitrary calls or re-lending.
contract SeriesVault is ISeriesVault {
    address public immutable market;
    IToken public immutable quote;
    ITermSettlement public immutable settlement;
    address public immutable buyer;
    address public immutable writer;
    uint64 public immutable maturity;
    uint128 public immutable quantity;
    uint128 public immutable strike;
    uint128 public immutable reserve;
    uint256 private immutable initialBalance;

    uint128 public remaining;
    uint128 private put;
    Phase private stage;
    bool private buyerPaid;
    bool private writerPaid;

    modifier onlyMarket() {
        if (msg.sender != market) revert OnlyMarket();
        _;
    }

    constructor(IToken cash, ITermSettlement fixing, ITermMarket.Order memory o) {
        market = msg.sender;
        quote = cash;
        settlement = fixing;
        buyer = o.buyer;
        writer = o.writer;
        maturity = o.maturity;
        quantity = o.quantity;
        strike = o.strike;
        reserve = PutMath.cost(o.quantity, o.strike);
        if (o.reserve != reserve || buyer == address(this) || writer == address(this)) revert ITermMarket.BadTerms();
        // Predicted CREATE addresses may already hold donations.
        initialBalance = cash.balanceOf(address(this));
    }

    function phase() public view returns (Phase) {
        if (stage == Phase.Active) {
            (bool recorded,,) = settlement.observation(maturity);
            if (recorded) return Phase.PriceFinalized;
        }
        return stage;
    }

    function lock() external onlyMarket {
        if (stage != Phase.Unfunded) revert InvalidPhase();
        if (quote.balanceOf(address(this)) != initialBalance + reserve) revert ITermMarket.TransferMismatch();
        remaining = reserve;
        stage = Phase.Active;
        emit ReserveLocked(reserve);
    }

    function allocate() external onlyMarket returns (uint128 price, uint128 payout) {
        (bool recorded,, uint128 fixing) = settlement.observation(maturity);
        if (stage != Phase.Active || !recorded) revert InvalidPhase();
        price = fixing;
        payout = PutMath.payout(quantity, strike, price);
        put = payout;
        stage = Phase.Claimable;
        emit Allocated(payout, reserve - payout);
    }

    function entitlement(bool buyerSide) public view returns (address to, uint128 amount, bool paid) {
        if (stage != Phase.Claimable && stage != Phase.Closed) revert InvalidPhase();
        return buyerSide ? (buyer, put, buyerPaid) : (writer, reserve - put, writerPaid);
    }

    function pay(bool buyerSide) external onlyMarket returns (address to, uint128 amount, bool closed) {
        bool paid;
        (to, amount, paid) = entitlement(buyerSide);
        if (paid) revert InvalidPhase();
        if (quote.balanceOf(address(this)) < remaining) revert UnfundedReserve();
        if (buyerSide) buyerPaid = true;
        else writerPaid = true;
        remaining -= amount;
        closed = buyerPaid && writerPaid;
        if (closed) stage = Phase.Closed;
        ExactTransfer.move(quote, address(this), to, amount);
        emit Paid(to, buyerSide, amount);
    }
}
