// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.28;

import {IPositionManager} from "../interfaces/IUniswapV3.sol";
import {IToken} from "../interfaces/IToken.sol";
import {IFixing} from "../interfaces/IFixing.sol";
import {ExactTransfer} from "../libraries/ExactTransfer.sol";
import {OptionMath} from "./OptionMath.sol";
import {V3Source} from "./V3Source.sol";
import {OptionReserve} from "./OptionReserve.sol";
import {ClearingHouse} from "./ClearingHouse.sol";
import {
    Series,
    Request,
    LimitOrder,
    Side,
    Policy,
    Trade,
    InvalidTerms,
    NotFillable,
    NotAuthorized,
    InvalidSource,
    InsufficientLots,
    Reentrant,
    BadPage
} from "./BookTypes.sol";

/// @notice Quote-driven, non-custodial European options venue. No operator, upgrade key,
/// margin, price discretion or arbitrary external calls. Resting bids escrow premium only.
/// Option reserves are segregated per strike, expiry and side in the clearing house.
contract OptionBook is V3Source {
    uint256 public constant MAX_BATCH = 16;
    IToken public immutable quote;
    IFixing public immutable oracle;
    ClearingHouse public immutable clearing;
    uint256 public escrowed;
    uint256 public orderCount;
    uint256 public tradeCount;
    uint256 public seriesCount;
    mapping(uint256 => LimitOrder) private orders;
    mapping(uint256 => Trade) private trades;
    mapping(uint256 => Series) private catalogue;
    mapping(bytes32 => uint256) public indexOf;
    mapping(uint256 => uint256) public listingOf;
    mapping(bytes32 => mapping(address => uint64)) public reservedLong;
    bool private entered;

    event Posted(uint256 indexed id, bytes32 indexed key, address indexed maker, Side side, uint64 price, uint32 lots);
    event Cancelled(uint256 indexed id, address indexed maker, uint32 unfilled, uint128 refunded);
    event Traded(
        uint256 indexed id,
        bytes32 indexed key,
        uint256 indexed makerOrder,
        uint256 otherOrder,
        address buyer,
        address seller,
        uint64 price,
        uint32 lots,
        bool resale
    );
    event Added(uint256 indexed index, bytes32 indexed key, uint64 expiry, uint64 strike, bool isCall);

    modifier guarded() {
        if (entered) revert Reentrant();
        entered = true;
        _;
        entered = false;
    }

    constructor(IPositionManager npm, IToken btc, IToken usd, IFixing source)
        V3Source(npm, address(btc), address(usd))
    {
        if (
            address(npm).code.length == 0 || address(source).code.length == 0 || btc == usd || btc.decimals() != 8
                || usd.decimals() != 6 || npm.factory().code.length == 0
        ) revert InvalidTerms();
        quote = usd;
        oracle = source;
        clearing = new ClearingHouse(btc, usd, source);
    }

    function order(uint256 id) external view returns (LimitOrder memory) {
        return orders[id];
    }

    function trade(uint256 id) external view returns (Trade memory) {
        return trades[id];
    }

    function series(uint256 id) external view returns (Series memory) {
        return catalogue[id];
    }

    function _register(Series memory s) private {
        bytes32 key = OptionMath.key(s);
        if (indexOf[key] == 0) {
            uint256 index = ++seriesCount;
            indexOf[key] = index;
            catalogue[index] = s;
            emit Added(index, key, s.expiry, s.strike, s.isCall);
        }
    }

    function available(bytes32 key, address account) public view returns (uint64) {
        OptionReserve v = clearing.vault(key);
        if (address(v) == address(0) || block.timestamp >= v.expiry()) return 0;
        (uint64 held,,,) = v.position(account);
        return held - reservedLong[key][account];
    }

    function _validate(Request memory r) private {
        OptionMath.checkPrice(r.series.strike);
        OptionMath.checkPrice(r.price);
        if (
            r.lots == 0 || r.counterparty == msg.sender || r.counterparty == address(this) || r.series.expiry % 60 != 0
                || r.series.expiry > block.timestamp + 730 days || r.deadline <= block.timestamp
                || r.deadline > r.series.expiry
        ) revert InvalidTerms();
        if (r.side == Side.Write) {
            if (r.liquidityPerLot == 0 || r.tokenId == 0) revert InvalidSource();
            uint256 prev = listingOf[r.tokenId];
            if (prev != 0) {
                LimitOrder storage old = orders[prev];
                if (old.maker == msg.sender && old.request.deadline > block.timestamp) revert InvalidSource();
                // A new owner may replace a stale listing only after proving ownership below.
                _cancel(prev);
            }
            _validateLot(r, msg.sender);
        } else {
            if (r.liquidityPerLot != 0 || r.tokenId != 0) revert InvalidSource();
            if (r.side == Side.Resale && available(OptionMath.key(r.series), msg.sender) < r.lots) {
                revert InsufficientLots();
            }
        }
    }

    /// @notice Take explicitly selected quotes at their resting prices, never beyond the limit.
    /// Limit posts the remainder. FillOrKill and ImmediateOrCancel never leave resting orders.
    function submit(Request calldata request, uint256[] calldata makers, Policy policy)
        external
        guarded
        returns (uint256 posted, uint32 filled)
    {
        return _submit(request, makers, policy);
    }

    /// @notice Atomic cancel and replace. A concurrent fill invalidates the edit.
    function replace(uint256 id, uint32 expected, Request calldata request, uint256[] calldata makers, Policy policy)
        external
        guarded
        returns (uint256 posted, uint32 filled)
    {
        LimitOrder storage old = orders[id];
        if (old.maker != msg.sender || old.remaining != expected) revert NotAuthorized();
        _cancel(id);
        return _submit(request, makers, policy);
    }

    function _submit(Request memory r, uint256[] calldata makers, Policy policy)
        private
        returns (uint256 posted, uint32 filled)
    {
        if (makers.length > MAX_BATCH) revert InvalidTerms();
        _validate(r);
        _register(r.series);
        uint32 rest = r.lots;
        for (uint256 i; i < makers.length && rest != 0; ++i) {
            uint256 id = makers[i];
            LimitOrder storage o = orders[id];
            if (!_live(o) || !_matches(o, r, msg.sender)) revert NotFillable();
            uint32 qty = rest < o.remaining ? rest : o.remaining;
            _consume(o, qty);
            bool buying = r.side == Side.Bid;
            _execute(
                buying ? o.request : r,
                buying ? msg.sender : o.maker,
                buying ? o.maker : msg.sender,
                qty,
                o.request.price,
                id,
                0,
                buying
            );
            rest -= qty;
        }
        filled = r.lots - rest;
        if (policy == Policy.Limit) {
            if (rest != 0) posted = _post(r, rest);
        } else if (filled == 0 || (policy == Policy.FillOrKill && rest != 0)) {
            revert NotFillable();
        }
    }

    function _post(Request memory r, uint32 rest) private returns (uint256 id) {
        id = ++orderCount;
        bytes32 key = OptionMath.key(r.series);
        r.lots = rest;
        orders[id] = LimitOrder(msg.sender, r, rest, uint64(block.timestamp), false);
        if (r.side == Side.Bid) {
            uint128 amount = OptionMath.cash(r.price, rest);
            escrowed += amount;
            ExactTransfer.move(quote, msg.sender, address(this), amount);
        } else if (r.side == Side.Write) {
            listingOf[r.tokenId] = id;
        } else {
            reservedLong[key][msg.sender] += rest;
        }
        emit Posted(id, key, msg.sender, r.side, r.price, rest);
    }

    function _matches(LimitOrder storage o, Request memory r, address taker) private view returns (bool) {
        Request storage q = o.request;
        bool buy = r.side == Side.Bid;
        return o.maker != taker && (q.side == Side.Bid) != buy
            && (q.counterparty == address(0) || q.counterparty == taker)
            && (r.counterparty == address(0) || r.counterparty == o.maker)
            && OptionMath.key(q.series) == OptionMath.key(r.series) && (buy ? r.price >= q.price : r.price <= q.price);
    }

    function _live(LimitOrder storage o) private view returns (bool) {
        return !o.cancelled && o.remaining != 0 && block.timestamp < o.request.deadline;
    }

    /// @dev A resting write is always rechecked at execution. A wallet may revoke
    /// NFT approval or change LP inventory while an order is open.
    function executable(uint256 id) public view returns (bool) {
        LimitOrder storage o = orders[id];
        if (!_live(o)) return false;
        Request storage r = o.request;
        if (r.side != Side.Write) return true;
        try this.inspect(r.tokenId, r.series.isCall) returns (Inventory memory inv) {
            return inv.owner == o.maker && inv.approved && inv.single
                && uint256(r.liquidityPerLot) * o.remaining <= inv.liquidity;
        } catch {
            return false;
        }
    }

    function _consume(LimitOrder storage o, uint32 qty) private {
        o.remaining -= qty;
        Request storage r = o.request;
        if (r.side == Side.Bid) escrowed -= OptionMath.cash(r.price, qty);
        else if (r.side == Side.Resale) reservedLong[OptionMath.key(r.series)][o.maker] -= qty;
        else if (o.remaining == 0) delete listingOf[r.tokenId];
    }

    /// @notice Cross compatible resting quotes at the older order's price.
    /// Only the bid maker receives any price improvement. The caller receives nothing.
    function cross(uint256 first, uint256 second) external guarded {
        LimitOrder storage a = orders[first];
        LimitOrder storage b = orders[second];
        if (first >= second || !_live(a) || !_live(b) || !_matches(a, b.request, b.maker)) revert NotFillable();
        uint32 qty = a.remaining < b.remaining ? a.remaining : b.remaining;
        bool buy = b.request.side == Side.Bid;
        _consume(a, qty);
        _consume(b, qty);
        if (buy && b.request.price > a.request.price) {
            ExactTransfer.move(quote, address(this), b.maker, OptionMath.cash(b.request.price - a.request.price, qty));
        }
        _execute(
            buy ? a.request : b.request,
            buy ? b.maker : a.maker,
            buy ? a.maker : b.maker,
            qty,
            a.request.price,
            first,
            second,
            buy
        );
    }

    function _execute(
        Request memory ask,
        address buyer,
        address seller,
        uint32 qty,
        uint64 price,
        uint256 makerId,
        uint256 otherId,
        bool buyerTook
    ) private {
        bytes32 key = OptionMath.key(ask.series);
        bool resale = ask.side == Side.Resale;
        if (resale) {
            clearing.resale(key, seller, buyer, qty);
        } else {
            (OptionReserve v, uint256 prior) = clearing.prepare(ask.series);
            _withdraw(ask, seller, qty, address(v));
            clearing.credit(ask.series, buyer, seller, qty, prior);
        }
        address payer = buyerTook && otherId == 0 ? buyer : address(this);
        ExactTransfer.move(quote, payer, seller, OptionMath.cash(price, qty));
        uint256 index = ++tradeCount;
        trades[index] =
            Trade(key, makerId, otherId, buyer, seller, price, qty, uint64(block.timestamp), resale, buyerTook);
        emit Traded(index, key, makerId, otherId, buyer, seller, price, qty, resale);
    }

    /// @notice Makers can cancel at will. Anyone can release expired orders to their maker.
    function cancel(uint256[] calldata ids) external guarded {
        if (ids.length == 0 || ids.length > MAX_BATCH) revert InvalidTerms();
        for (uint256 i; i < ids.length; ++i) {
            LimitOrder storage o = orders[ids[i]];
            if (o.maker != msg.sender && block.timestamp < o.request.deadline) revert NotAuthorized();
            _cancel(ids[i]);
        }
    }

    function _cancel(uint256 id) private {
        LimitOrder storage o = orders[id];
        if (o.cancelled || o.remaining == 0) revert NotFillable();
        uint32 unfilled = o.remaining;
        o.cancelled = true;
        _consume(o, unfilled);
        // Retain the unfilled amount for history. cancelled closes the order.
        o.remaining = unfilled;
        uint128 refund;
        if (o.request.side == Side.Bid) {
            refund = OptionMath.cash(o.request.price, unfilled);
            ExactTransfer.move(quote, address(this), o.maker, refund);
        }
        emit Cancelled(id, o.maker, unfilled, refund);
    }

    /// @notice Anyone can settle a series. Cached observations take precedence over hints.
    function finalize(bytes32 key, uint80 round) external guarded {
        clearing.finalize(key, round);
    }

    /// @notice No caller-controlled destination. Claims may be made in either order.
    function claim(bytes32 key, address account, bool longSide) external guarded {
        clearing.claim(key, account, longSide);
    }

    /// @notice Convenience for keepers and the UI. Each call concerns only one holder.
    function settleAndClaim(bytes32 key, uint80 round, address account, bool longSide) external guarded {
        OptionReserve v = clearing.vault(key);
        if (address(v) == address(0)) revert NotFillable();
        if (!v.fixedPrice()) clearing.finalize(key, round);
        clearing.claim(key, account, longSide);
    }

    /// @notice Settle up to 16 series, paying both sides held by the caller.
    /// Already paid legs are skipped, including those paid by an independent keeper.
    /// A missing observation reverts the batch. Individual settlement remains available.
    function claimAll(bytes32[] calldata keys, uint80[] calldata rounds) external guarded returns (uint256 paid) {
        if (keys.length == 0 || keys.length > MAX_BATCH || keys.length != rounds.length) revert InvalidTerms();
        for (uint256 i; i < keys.length; ++i) {
            bytes32 key = keys[i];
            OptionReserve v = clearing.vault(key);
            if (address(v) == address(0)) revert NotFillable();
            (uint64 longs, uint64 shorts, bool longPaid, bool shortPaid) = v.position(msg.sender);
            bool takeLong = longs != 0 && !longPaid;
            bool takeShort = shorts != 0 && !shortPaid;
            if (!takeLong && !takeShort) continue;
            if (!v.fixedPrice()) clearing.finalize(key, rounds[i]);
            if (takeLong) {
                clearing.claim(key, msg.sender, true);
                ++paid;
            }
            if (takeShort) {
                clearing.claim(key, msg.sender, false);
                ++paid;
            }
        }
        if (paid == 0) revert NotFillable();
    }

    function orderPage(uint256 start, uint256 count)
        external
        view
        returns (LimitOrder[] memory rows, bool[] memory live)
    {
        uint256 n = _size(start, count, orderCount);
        rows = new LimitOrder[](n);
        live = new bool[](n);
        for (uint256 i; i < n; ++i) {
            rows[i] = orders[start + i];
            live[i] = executable(start + i);
        }
    }

    function tradePage(uint256 start, uint256 count) external view returns (Trade[] memory rows) {
        uint256 n = _size(start, count, tradeCount);
        rows = new Trade[](n);
        for (uint256 i; i < n; ++i) {
            rows[i] = trades[start + i];
        }
    }

    function seriesPage(uint256 start, uint256 count) external view returns (Series[] memory rows) {
        uint256 n = _size(start, count, seriesCount);
        rows = new Series[](n);
        for (uint256 i; i < n; ++i) {
            rows[i] = catalogue[start + i];
        }
    }

    function _size(uint256 start, uint256 count, uint256 total) private pure returns (uint256) {
        if (start == 0 || count > 64) revert BadPage();
        if (start > total) return 0;
        uint256 left = total + 1 - start;
        return left < count ? left : count;
    }
}
