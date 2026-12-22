// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.28;

import {IToken} from "./interfaces/IToken.sol";
import {IPositionManager} from "./interfaces/IUniswapV3.sol";
import {IFixing} from "./interfaces/IFixing.sol";
import {ITermMarket} from "./interfaces/ITermMarket.sol";
import {ITermSettlement} from "./interfaces/ITermSettlement.sol";
import {ISeriesVault} from "./interfaces/ISeriesVault.sol";
import {TermSettlement} from "./settlement/TermSettlement.sol";
import {SeriesVault} from "./vault/SeriesVault.sol";
import {WriterIntent} from "./ratifiers/WriterIntent.sol";
import {UniswapV3Adapter} from "./adapters/UniswapV3Adapter.sol";
import {EventsLib} from "./libraries/EventsLib.sol";
import {PutMath} from "./libraries/PutMath.sol";
import {ExactTransfer} from "./libraries/ExactTransfer.sol";

/// @notice One immutable BTC (8 decimals) / cash (6 decimals) market. Only this entry
/// point needs NFT approval. Each fill has a separate custodian and indivisible rights.
contract TermMarket is ITermMarket {
    IPositionManager public immutable manager;
    IToken public immutable quote;
    address public immutable underlying;
    IFixing public immutable oracle;
    ITermSettlement public immutable settlement;

    uint256 public count;
    uint256 public locked;
    mapping(uint256 => Order) private orders;
    mapping(uint256 tokenId => uint256 id) public listingOf;
    mapping(uint256 id => ISeriesVault) public vaultOf;
    mapping(address writer => mapping(uint256 nonce => bool)) public nonceUsed;
    mapping(bytes32 instrument => uint256 quantity) public unsettledQuantity;
    bool private entered;

    modifier guarded() {
        if (entered) revert Reentered();
        entered = true;
        _;
        entered = false;
    }

    constructor(IPositionManager npm, address base, IToken cash, IFixing source) {
        if (
            address(npm).code.length == 0 || address(source).code.length == 0 || base == address(cash)
                || IToken(base).decimals() != 8 || cash.decimals() != 6
        ) revert BadTerms();
        manager = npm;
        underlying = base;
        quote = cash;
        oracle = source;
        settlement = new TermSettlement(source);
        emit EventsLib.MarketCreated(address(npm), base, address(cash), address(source), address(settlement));
    }

    function order(uint256 id) external view returns (Order memory) {
        return orders[id];
    }

    /// @dev Fixed-width projection used by the v1 API. Vault.phase() also exposes
    /// the intermediate PriceFinalized state before allocation.
    function page(uint256 start, uint256 size) external view returns (Order[] memory rows) {
        if (start == 0 || size > 64) revert BadTerms();
        uint256 available = start > count ? 0 : count + 1 - start;
        if (size > available) size = available;
        rows = new Order[](size);
        for (uint256 i; i < size; ++i) {
            rows[i] = orders[start + i];
        }
    }

    /// @notice Within this market the pair, put direction and settlement rule never vary.
    function instrumentId(uint128 strike, uint64 maturity) public view returns (bytes32) {
        return keccak256(abi.encode(address(this), strike, maturity));
    }

    function cost(uint128 quantity, uint128 price) external pure returns (uint128) {
        return PutMath.cost(quantity, price);
    }

    function inspect(uint256 tokenId)
        public
        view
        returns (address owner, uint128 available, bool quoteOnly, bool approved)
    {
        return UniswapV3Adapter.inspect(manager, underlying, address(quote), tokenId);
    }

    function _eligible(Order storage o) private view {
        (address owner, uint128 available, bool onlyQuote, bool approved) = inspect(o.tokenId);
        if (owner != o.writer || !approved || !onlyQuote || available < o.liquidity) revert Ineligible();
    }

    /// @notice Offer authorization by the writer's own transaction. Unique ID consumed on fill/cancel.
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
        id = _post(
            Offer(msg.sender, restrictedTo, tokenId, liquidity, quantity, strike, premium, maturity, deadline, 0)
        );
        _eligible(orders[id]);
    }

    function _post(Offer memory terms) private returns (uint256 id) {
        if (
            terms.liquidity == 0 || terms.quantity == 0 || terms.strike == 0 || terms.premium == 0
                || terms.deadline <= block.timestamp || terms.maturity <= terms.deadline || terms.buyer == terms.writer
                || terms.buyer == address(this)
        ) revert BadTerms();
        uint256 prev = listingOf[terms.tokenId];
        if (prev != 0) {
            if (orders[prev].deadline >= block.timestamp && orders[prev].writer == terms.writer) revert WrongState();
            _cancel(prev);
        }
        id = ++count;
        Order storage o = orders[id];
        o.writer = terms.writer;
        o.restrictedTo = terms.buyer;
        o.tokenId = terms.tokenId;
        o.liquidity = terms.liquidity;
        o.quantity = terms.quantity;
        o.strike = terms.strike;
        o.premium = terms.premium;
        o.maturity = terms.maturity;
        o.deadline = terms.deadline;
        o.reserve = PutMath.cost(o.quantity, o.strike);
        o.state = State.Open;
        listingOf[o.tokenId] = id;
        EventsLib.terms(id, instrumentId(o.strike, o.maturity), o);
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
        emit EventsLib.Cancelled(id);
    }

    function hashOffer(Offer calldata offer) public view returns (bytes32) {
        return WriterIntent.digest(offer, address(manager), underlying, address(quote), address(oracle));
    }

    function invalidateNonce(uint256 nonce) external guarded {
        _consume(msg.sender, nonce);
    }

    function _consume(address writer, uint256 nonce) private {
        if (nonceUsed[writer][nonce]) revert NonceUnavailable();
        nonceUsed[writer][nonce] = true;
        emit EventsLib.NonceConsumed(writer, nonce);
    }

    /// @notice A buyer (including a loan escrow) accepts a private quote. No relayer
    /// may choose the buyer or spend another user's approval.
    function fillSigned(Offer calldata offer, bytes calldata signature) external guarded returns (uint256 id) {
        if (offer.buyer != msg.sender) revert Unauthorized();
        bytes32 digest = hashOffer(offer);
        WriterIntent.check(offer.writer, digest, signature);
        _consume(offer.writer, offer.nonce);
        id = _post(offer);
        _fill(id);
        emit EventsLib.SignedOrderFilled(id, digest, offer.nonce);
    }

    function fill(uint256 id) external guarded {
        _fill(id);
    }

    function _fill(uint256 id) private {
        Order storage o = orders[id];
        if (o.state != State.Open || block.timestamp > o.deadline) revert WrongState();
        if (msg.sender == o.writer || (o.restrictedTo != address(0) && o.restrictedTo != msg.sender)) {
            revert Unauthorized();
        }
        _eligible(o);
        o.buyer = msg.sender;
        delete listingOf[o.tokenId];
        ISeriesVault vault = new SeriesVault(quote, settlement, o);
        UniswapV3Adapter.convert(manager, address(quote) < underlying, o, id, address(vault));
        vault.lock();
        ExactTransfer.move(quote, msg.sender, o.writer, o.premium);
        vaultOf[id] = vault;
        o.state = State.Active;
        locked += o.reserve;
        unsettledQuantity[instrumentId(o.strike, o.maturity)] += o.quantity;
        emit EventsLib.Filled(id, msg.sender, o.reserve, o.premium);
    }

    function _active(uint256 id) private view returns (Order storage o) {
        o = orders[id];
        if (o.state != State.Active || block.timestamp < o.maturity) revert WrongState();
    }

    function finalizePrice(uint256 id, uint80 round) external guarded {
        Order storage o = _active(id);
        settlement.record(o.maturity, round);
    }

    function allocate(uint256 id) external guarded {
        Order storage o = _active(id);
        (bool recorded, uint80 round,) = settlement.observation(o.maturity);
        if (!recorded) revert WrongState();
        _allocate(id, o, round);
    }

    /// @notice Backward-compatible shortcut. Once a fixing exists, the cached round
    /// wins even if a caller supplies a different round hint for another strike.
    function finalize(uint256 id, uint80 round) external guarded {
        Order storage o = _active(id);
        (bool recorded, uint80 cached,) = settlement.observation(o.maturity);
        if (!recorded) settlement.record(o.maturity, round);
        _allocate(id, o, recorded ? cached : round);
    }

    function _allocate(uint256 id, Order storage o, uint80 round) private {
        (o.fixing, o.payout) = vaultOf[id].allocate();
        o.state = State.Claimable;
        unsettledQuantity[instrumentId(o.strike, o.maturity)] -= o.quantity;
        emit EventsLib.PriceFinalized(id, round, o.fixing, o.payout);
    }

    function claim(uint256 id, bool buyerSide) external guarded {
        Order storage o = orders[id];
        if (o.state != State.Claimable || (buyerSide ? o.buyerPaid : o.writerPaid)) revert WrongState();
        (address to, uint128 amount, bool closed) = vaultOf[id].pay(buyerSide);
        if (buyerSide) o.buyerPaid = true;
        else o.writerPaid = true;
        if (closed) o.state = State.Closed;
        locked -= amount;
        emit EventsLib.Claimed(id, to, buyerSide, amount);
    }
}
