// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.28;

import {IToken, IPositionManager, IFactory, IPool, IFixing} from "./Interfaces.sol";

/// @notice Fixed BTC (8 decimals) / quote (6 decimals) market. One signed
/// listing transaction per offer, one fill per id, no relayer or admin keys.
contract TermMarket {
    enum State {
        Missing,
        Open,
        Cancelled,
        Active,
        Claimable,
        Closed
    }

    struct Order {
        address writer;
        address buyer; // zero until fill
        address restrictedTo; // e.g. a loan escrow
        uint256 tokenId;
        uint128 liquidity;
        uint128 quantity;
        uint128 strike;
        uint128 premium;
        uint64 maturity;
        uint64 deadline;
        uint128 reserve;
        uint128 fixing;
        uint128 payout;
        State state;
        bool buyerPaid;
        bool writerPaid;
    }

    IPositionManager public immutable manager;
    IToken public immutable quote;
    address public immutable underlying;
    IFixing public immutable oracle;
    uint256 public count;
    uint256 public locked;
    mapping(uint256 => Order) private orders;
    mapping(uint256 => uint256) public listingOf;
    bool private entered;

    event Listed(uint256 indexed id, address indexed writer, uint256 indexed tokenId);
    event Cancelled(uint256 indexed id);
    event Filled(uint256 indexed id, address indexed buyer, uint128 reserve, uint128 premium);
    event PriceFinalized(uint256 indexed id, uint80 round, uint128 price, uint128 payout);
    event Claimed(uint256 indexed id, address indexed recipient, bool buyerSide, uint128 amount);
    error BadTerms();
    error Ineligible();
    error WrongState();
    error Unauthorized();
    error TransferMismatch();
    error Reentered();

    modifier guarded() {
        if (entered) revert Reentered();
        entered = true;
        _;
        entered = false;
    }

    constructor(IPositionManager npm, address base, IToken cash, IFixing source) {
        if (
            address(npm).code.length == 0 || address(source).code.length == 0 || IToken(base).decimals() != 8
                || cash.decimals() != 6
        ) revert BadTerms();
        manager = npm;
        underlying = base;
        quote = cash;
        oracle = source;
    }

    function order(uint256 id) external view returns (Order memory) {
        return orders[id];
    }

    /// @dev Bounded reads for wallet and indexer. IDs start at 1.
    function page(uint256 start, uint256 size) external view returns (Order[] memory rows) {
        if (start == 0 || size > 64) revert BadTerms();
        uint256 remaining = start > count ? 0 : count + 1 - start;
        if (size > remaining) size = remaining;
        rows = new Order[](size);
        for (uint256 i; i < size; ++i) {
            rows[i] = orders[start + i];
        }
    }

    function cost(uint128 quantity, uint128 price) public pure returns (uint128) {
        uint256 n = uint256(quantity) * price;
        uint256 result = n == 0 ? 0 : (n - 1) / 1e8 + 1;
        if (result > type(uint128).max) revert BadTerms();
        return uint128(result);
    }

    function inspect(uint256 tokenId)
        public
        view
        returns (address owner, uint128 available, bool quoteOnly, bool approved)
    {
        owner = manager.ownerOf(tokenId);
        (,, address a, address b, uint24 fee, int24 lower, int24 upper, uint128 liq,,,,) = manager.positions(tokenId);
        bool reversed = a == address(quote);
        if (reversed ? b != underlying : a != underlying || b != address(quote)) revert Ineligible();
        address pool = IFactory(manager.factory()).getPool(a, b, fee);
        if (pool == address(0)) revert Ineligible();
        (, int24 tick,,,,,) = IPool(pool).slot0();
        return (
            owner,
            liq,
            reversed ? tick < lower : tick >= upper,
            manager.getApproved(tokenId) == address(this) || manager.isApprovedForAll(owner, address(this))
        );
    }

    function _eligible(Order storage o) private view {
        (address owner, uint128 available, bool onlyQuote, bool approved) = inspect(o.tokenId);
        if (owner != o.writer || !approved || !onlyQuote || available < o.liquidity) revert Ineligible();
    }

    /// @notice Posting signs the full intent via the chain transaction. The market's
    /// manager, pair and fixing rule are immutable. No funds move until acceptance.
    function list(
        uint256 tokenId,
        uint128 liquidity,
        uint128 quantity,
        uint128 strike,
        uint128 premium,
        uint64 maturity,
        uint64 deadline,
        address restrictedTo
    ) external guarded returns (uint256 id) {
        if (
            liquidity == 0 || quantity == 0 || strike == 0 || premium == 0 || deadline <= block.timestamp
                || maturity <= deadline || restrictedTo == msg.sender || restrictedTo == address(this)
        ) revert BadTerms();
        uint256 prev = listingOf[tokenId];
        if (prev != 0) {
            if (orders[prev].deadline >= block.timestamp && orders[prev].writer == msg.sender) revert WrongState();
            _cancel(prev);
        }
        id = ++count;
        Order storage o = orders[id];
        o.writer = msg.sender;
        o.restrictedTo = restrictedTo;
        o.tokenId = tokenId;
        o.liquidity = liquidity;
        o.quantity = quantity;
        o.strike = strike;
        o.premium = premium;
        o.maturity = maturity;
        o.deadline = deadline;
        o.reserve = cost(quantity, strike);
        o.state = State.Open;
        _eligible(o);
        listingOf[tokenId] = id;
        emit Listed(id, msg.sender, tokenId);
    }

    function cancel(uint256 id) external guarded {
        Order storage o = orders[id];
        if (o.state != State.Open) revert WrongState();
        if (msg.sender != o.writer && block.timestamp <= o.deadline) revert Unauthorized();
        _cancel(id);
    }

    function _cancel(uint256 id) private {
        orders[id].state = State.Cancelled;
        delete listingOf[orders[id].tokenId];
        emit Cancelled(id);
    }

    function fill(uint256 id) external guarded {
        Order storage o = orders[id];
        if (o.state != State.Open || block.timestamp > o.deadline) revert WrongState();
        if (msg.sender == o.writer || (o.restrictedTo != address(0) && o.restrictedTo != msg.sender)) {
            revert Unauthorized();
        }
        _eligible(o);
        o.buyer = msg.sender;
        o.state = State.Active;
        delete listingOf[o.tokenId];
        _fund(o);
        locked += o.reserve;
        uint256 beforePremium = quote.balanceOf(o.writer);
        if (
            !quote.transferFrom(msg.sender, o.writer, o.premium)
                || quote.balanceOf(o.writer) != beforePremium + o.premium
        ) {
            revert TransferMismatch();
        }
        emit Filled(id, msg.sender, o.reserve, o.premium);
    }

    function _fund(Order storage o) private {
        bool first = address(quote) < underlying; // canonical v3 token ordering
        uint128 r = o.reserve;
        (uint256 x, uint256 y) = manager.decreaseLiquidity(
            IPositionManager.DecreaseLiquidityParams(o.tokenId, o.liquidity, first ? r : 0, first ? 0 : r, o.deadline)
        );
        if (first ? x < r || y != 0 : y < r || x != 0) revert Ineligible();
        // Only collect the reserve. Surplus, accrued fees and prior owed balances
        // stay on the owner's NFT, including all non-quote assets.
        uint256 previous = quote.balanceOf(address(this));
        (x, y) = manager.collect(IPositionManager.CollectParams(o.tokenId, address(this), first ? r : 0, first ? 0 : r));
        if (x != (first ? r : 0) || y != (first ? 0 : r) || quote.balanceOf(address(this)) != previous + r) {
            revert TransferMismatch();
        }
    }

    function finalize(uint256 id, uint80 round) external guarded {
        Order storage o = orders[id];
        if (o.state != State.Active || block.timestamp < o.maturity) revert WrongState();
        o.fixing = oracle.priceAt(o.maturity, round);
        o.payout = o.strike > o.fixing ? cost(o.quantity, o.strike - o.fixing) : 0;
        o.state = State.Claimable;
        emit PriceFinalized(id, round, o.fixing, o.payout);
    }

    /// @notice Permissionless trigger. Destinations are immutable, including escrow buyers.
    function claim(uint256 id, bool buyerSide) external guarded {
        Order storage o = orders[id];
        if (o.state != State.Claimable || (buyerSide ? o.buyerPaid : o.writerPaid)) revert WrongState();
        address to = buyerSide ? o.buyer : o.writer;
        uint128 amount = buyerSide ? o.payout : o.reserve - o.payout;
        if (buyerSide) o.buyerPaid = true;
        else o.writerPaid = true;
        if (o.buyerPaid && o.writerPaid) o.state = State.Closed;
        locked -= amount;
        if (amount != 0) {
            uint256 beforeBalance = quote.balanceOf(to);
            if (!quote.transfer(to, amount) || quote.balanceOf(to) != beforeBalance + amount) {
                revert TransferMismatch();
            }
        }
        if (quote.balanceOf(address(this)) < locked) revert TransferMismatch();
        emit Claimed(id, to, buyerSide, amount);
    }
}
