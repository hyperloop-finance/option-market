// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.28;

import {BookFixture, BookVm, MockPositions} from "./BookFixture.sol";
import {TestCoin, TestFixing} from "../Fixtures.sol";
import {OptionBook} from "../../src/exchange/OptionBook.sol";
import {OptionReserve} from "../../src/exchange/OptionReserve.sol";
import {OptionMath} from "../../src/exchange/OptionMath.sol";
import {Request, Series, Side, Policy, LimitOrder, Trade} from "../../src/exchange/BookTypes.sol";

/// @dev Positive model. Every generated step must succeed. All bids are prefunded,
/// all posted asks have a current inventory source, and actors never trade with themselves.
contract ExchangeActions {
    BookVm private constant vm = BookVm(address(uint160(uint256(keccak256("hevm cheat code")))));
    OptionBook private immutable book;
    MockPositions private immutable npm;
    TestFixing private immutable source;
    uint64 public immutable expiry;
    address[4] private users;

    constructor(OptionBook b, MockPositions m, TestFixing f, uint64 t, address[4] memory actors) {
        book = b;
        npm = m;
        source = f;
        expiry = t;
        users = actors;
    }

    function _one(uint256 id) private pure returns (uint256[] memory ids) {
        ids = new uint256[](1);
        ids[0] = id;
    }

    function _terms(address who, Series memory s, Side side, uint64 price, uint32 qty)
        private
        returns (Request memory r)
    {
        r = Request(s, side, price, qty, s.expiry, 0, 0, address(0));
        if (side == Side.Write) {
            r.liquidityPerLot = OptionMath.collateral(s, 1) + 1;
            vm.prank(who);
            r.tokenId = npm.open(s.isCall, r.liquidityPerLot * qty, address(book));
        }
    }

    function post(uint8 actor, uint8 kind, bool isCall, uint16 size, uint16 limit) external {
        if (block.timestamp >= expiry || book.orderCount() >= 20) return;
        Series memory s = Series(expiry, 80_000e6, isCall);
        address owner = users[actor % 4];
        uint32 qty = uint32(size % 50) + 1;
        Side side = Side(kind % 3);
        if (side == Side.Resale) {
            uint64 capacity = book.available(OptionMath.key(s), owner);
            if (capacity == 0) return;
            if (qty > capacity) qty = uint32(capacity);
        }
        Request memory r = _terms(owner, s, side, (uint64(limit % 100) + 1) * 100e6, qty);
        vm.prank(owner);
        book.submit(r, new uint256[](0), Policy.Limit);
    }

    function take(uint8 index, uint8 actor, uint8 size, bool resale) external {
        uint256 count = book.orderCount();
        if (count == 0 || block.timestamp >= expiry) return;
        uint256 id = 1 + index % count;
        if (!book.executable(id)) return;
        LimitOrder memory o = book.order(id);
        address who = users[actor % 4];
        if (who == o.maker) who = users[(uint256(actor) + 1) % 4];
        uint32 qty = size % o.remaining + 1;
        Side side = o.request.side == Side.Bid ? Side.Write : Side.Bid;
        if (side == Side.Write && resale && book.available(OptionMath.key(o.request.series), who) >= qty) {
            side = Side.Resale;
        }
        Request memory r = _terms(who, o.request.series, side, o.request.price, qty);
        vm.prank(who);
        book.submit(r, _one(id), Policy.FillOrKill);
    }

    function replace(uint8 index, uint16 newPrice) external {
        if (block.timestamp >= expiry || book.orderCount() == 0 || book.orderCount() >= 20) return;
        uint256 id = 1 + index % book.orderCount();
        if (!book.executable(id)) return;
        LimitOrder memory o = book.order(id);
        o.request.price = (uint64(newPrice % 100) + 1) * 100e6;
        o.request.lots = o.remaining;
        vm.prank(o.maker);
        book.replace(id, o.remaining, o.request, new uint256[](0), Policy.Limit);
    }

    function cross(uint8 firstIndex) external {
        uint256 count = book.orderCount();
        if (block.timestamp >= expiry || count < 2) return;
        uint256 first = 1 + firstIndex % (count - 1);
        if (!book.executable(first)) return;
        LimitOrder memory a = book.order(first);
        for (uint256 second = first + 1; second <= count; ++second) {
            LimitOrder memory b = book.order(second);
            if (a.maker == b.maker || a.request.series.isCall != b.request.series.isCall || !book.executable(second)) {
                continue;
            }
            bool bid = a.request.side == Side.Bid;
            if (bid == (b.request.side == Side.Bid)) continue;
            if (bid ? a.request.price < b.request.price : a.request.price > b.request.price) continue;
            book.cross(first, second);
            return;
        }
    }

    function cancel(uint8 index) external {
        if (book.orderCount() == 0) return;
        uint256 id = 1 + index % book.orderCount();
        LimitOrder memory o = book.order(id);
        if (o.cancelled || o.remaining == 0) return;
        vm.prank(o.maker);
        book.cancel(_one(id));
    }

    function mature(uint8 actor, bool isCall, bool longSide, uint64 price) external {
        if (book.tradeCount() < 3) return;
        bytes32 key = OptionMath.key(Series(expiry, 80_000e6, isCall));
        OptionReserve v = book.clearing().vault(key);
        if (address(v) == address(0)) return;
        if (block.timestamp < expiry) {
            vm.warp(expiry);
            source.set(price % 170_000e6);
        }
        if (!v.fixedPrice()) book.finalize(key, 1);
        address who = users[actor % 4];
        (uint64 lots,) = v.claimable(who, longSide);
        if (lots != 0) book.claim(key, who, longSide);
    }
}

contract BookInvariantTest is BookFixture {
    address[] private targets;

    function setUp() public override {
        super.setUp();
        targets.push(address(new ExchangeActions(book, npm, feed, expiry, [alice, bob, chris, dan])));
    }

    function targetContracts() external view returns (address[] memory) {
        return targets;
    }

    function invariantEscrowBackingSupplyAndHolderRights() public view {
        uint256 premium;
        uint64[4][2] memory reserved;
        address[4] memory actors = [alice, bob, chris, dan];
        for (uint256 i = 1; i <= book.orderCount(); ++i) {
            LimitOrder memory o = book.order(i);
            if (o.cancelled || o.remaining == 0) continue;
            require(o.remaining <= o.request.lots);
            if (o.request.side == Side.Bid) premium += uint256(o.remaining) * o.request.price / 1000;
            if (o.request.side == Side.Write) require(book.listingOf(o.request.tokenId) == i);
            if (o.request.side == Side.Resale) {
                for (uint256 j; j < 4; ++j) {
                    if (o.maker == actors[j]) reserved[o.request.series.isCall ? 1 : 0][j] += o.remaining;
                }
            }
        }
        require(
            book.escrowed() == premium && cash.balanceOf(address(book)) == premium && btc.balanceOf(address(book)) == 0
        );
        for (uint256 i; i < 2; ++i) {
            bytes32 id = key(i == 1);
            OptionReserve v = house.vault(id);
            uint256 locked = i == 1 ? house.lockedBase() : house.lockedQuote();
            if (address(v) == address(0)) {
                require(locked == 0);
                continue;
            }
            uint256 longs;
            uint256 shorts;
            uint256 redeemedLong;
            uint256 redeemedShort;
            uint256 payments;
            for (uint256 j; j < 4; ++j) {
                (uint64 x, uint64 y, bool l, bool s) = v.position(actors[j]);
                payments += uint256(v.longReceived(actors[j])) + uint256(v.shortReceived(actors[j]));
                longs += x;
                shorts += y;
                if (l) redeemedLong += x;
                if (s) redeemedShort += y;
                require(book.reservedLong(id, actors[j]) == reserved[i][j] && x >= reserved[i][j]);
                if (block.timestamp < expiry) require(book.available(id, actors[j]) == x - reserved[i][j]);
            }
            require(longs == shorts && longs == v.totalLots());
            require(v.redeemedLong() == redeemedLong && v.redeemedShort() == redeemedShort);
            uint256 deposited = i == 1 ? longs * 100_000 : longs * 80_000_000;
            uint256 buyerPool = v.longPool();
            require(buyerPool <= deposited);
            uint256 due =
                deposited - buyerPool * redeemedLong / longs - (deposited - buyerPool) * redeemedShort / shorts;
            require(due + payments == deposited);
            require((i == 1 ? btc : cash).balanceOf(address(v)) == due && locked == due && v.outstanding() == due);
        }
    }
}

contract OptionArithmeticTest {
    function testFuzzPayoffRounding(uint64 rawStrike, uint64 lots, uint128 fixing, bool call_) external pure {
        uint64 strike = rawStrike - rawStrike % 10_000;
        if (strike == 0) strike = 10_000;
        Series memory s = Series(60, strike, call_);
        uint256 amount = OptionMath.payout(s, lots, fixing);
        uint256 supply = call_ ? uint256(lots) * 100000 : uint256(lots) * strike / 1000;
        require(amount <= supply && supply == OptionMath.collateral(s, lots));
        if (call_ ? fixing <= strike : fixing >= strike) {
            require(amount == 0);
            return;
        }
        uint256 numerator = call_ ? supply * (fixing - strike) : uint256(lots) * (strike - fixing);
        uint256 denominator = call_ ? fixing : 1000;
        require(amount * denominator >= numerator && amount * denominator - numerator < denominator);
    }

    function testFuzzAllClaimOrdersConserve(uint128 amount, uint64 a, uint64 b, uint64 c) external pure {
        a /= 3;
        b /= 3;
        c /= 3;
        uint64 total = a + b + c;
        if (total == 0) return;
        uint256 x = OptionMath.share(amount, total, 0, a);
        uint256 y = OptionMath.share(amount, total, a, b);
        uint256 z = OptionMath.share(amount, total, a + b, c);
        require(x + y + z == amount);
        require(x == uint256(amount) * a / total);
        uint256 yFloor = uint256(amount) * b / total;
        require(y >= yFloor && y <= yFloor + 1);
    }
}
