// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.28;

import {TestCoin, TestFixing} from "../Fixtures.sol";
import {IPositionManager} from "../../src/interfaces/IUniswapV3.sol";
import {IToken} from "../../src/interfaces/IToken.sol";
import {IFixing} from "../../src/interfaces/IFixing.sol";
import {OptionMath} from "../../src/exchange/OptionMath.sol";
import {OptionBook} from "../../src/exchange/OptionBook.sol";
import {OptionLens} from "../../src/exchange/OptionLens.sol";
import {ClearingHouse} from "../../src/exchange/ClearingHouse.sol";
import {OptionReserve} from "../../src/exchange/OptionReserve.sol";
import {Request, LimitOrder, Series, Side, Policy} from "../../src/exchange/BookTypes.sol";

interface BookVm {
    function prank(address) external;
    function startPrank(address) external;
    function stopPrank() external;
    function warp(uint256) external;
    function expectRevert(bytes4) external;
    function expectRevert() external;
}

/// @dev Accounting fixture. The integration suite also runs upstream V3 bytecode.
contract MockPositions {
    struct LP {
        address owner;
        address approved;
        bool isCall;
        uint128 liquidity;
        uint128 owed;
        uint128 other;
    }
    TestCoin public immutable base;
    TestCoin public immutable quote;
    uint256 public count;
    int24 public tick;
    bool public shortfall;
    bool public checkGuard;
    mapping(uint256 => LP) public nft;

    constructor(TestCoin btc, TestCoin cash) {
        base = btc;
        quote = cash;
    }

    function factory() external view returns (address) {
        return address(this);
    }

    function getPool(address, address, uint24) external view returns (address) {
        return address(this);
    }

    function slot0() external view returns (uint160, int24, uint16, uint16, uint16, uint8, bool) {
        return (uint160(1 << 96), tick, 0, 0, 0, 0, true);
    }

    function setTick(int24 value) external {
        tick = value;
    }

    function setFlags(bool less, bool guard) external {
        shortfall = less;
        checkGuard = guard;
    }

    function ownerOf(uint256 id) external view returns (address) {
        return nft[id].owner;
    }

    function getApproved(uint256 id) external view returns (address) {
        return nft[id].approved;
    }

    function isApprovedForAll(address, address) external pure returns (bool) {
        return false;
    }

    function approve(address a, uint256 id) external {
        require(nft[id].owner == msg.sender);
        nft[id].approved = a;
    }

    function transfer(address to, uint256 id) external {
        require(nft[id].owner == msg.sender);
        nft[id].owner = to;
        nft[id].approved = address(0);
    }

    function open(bool call_, uint128 amount, address approval) external returns (uint256 id) {
        id = ++count;
        nft[id] = LP(msg.sender, approval, call_, amount, 7, 13);
        (call_ ? base : quote).mint(address(this), amount + 7);
    }

    function first(LP storage p) private view returns (bool) {
        return (address(base) < address(quote)) == p.isCall;
    }

    function positions(uint256 id)
        external
        view
        returns (uint96, address, address, address, uint24, int24, int24, uint128, uint256, uint256, uint128, uint128)
    {
        address x = address(base);
        address y = address(quote);
        if (x > y) (x, y) = (y, x);
        LP storage p = nft[id];
        bool left = first(p);
        return (
            0,
            address(0),
            x,
            y,
            3000,
            left ? int24(60) : int24(-120),
            left ? int24(120) : int24(-60),
            p.liquidity,
            0,
            0,
            left ? p.owed : p.other,
            left ? p.other : p.owed
        );
    }

    function decreaseLiquidity(IPositionManager.DecreaseLiquidityParams calldata params)
        external
        returns (uint256, uint256)
    {
        LP storage p = nft[params.tokenId];
        require(p.approved == msg.sender && block.timestamp <= params.deadline);
        p.liquidity -= params.liquidity;
        p.owed += params.liquidity;
        return first(p) ? (params.liquidity, uint128(0)) : (uint128(0), params.liquidity);
    }

    function collect(IPositionManager.CollectParams calldata params) external returns (uint256, uint256) {
        LP storage p = nft[params.tokenId];
        require(p.approved == msg.sender);
        bool left = first(p);
        uint128 n = left ? params.amount0Max : params.amount1Max;
        p.owed -= n;
        if (checkGuard) {
            (bool ok, bytes memory err) =
                msg.sender.call(abi.encodeWithSignature("finalize(bytes32,uint80)", bytes32(0), 1));
            require(!ok && bytes4(err) == bytes4(keccak256("Reentrant()")));
        }
        (p.isCall ? base : quote).transfer(params.recipient, shortfall ? n - 1 : n);
        return left ? (n, uint128(0)) : (uint128(0), n);
    }
}

abstract contract BookFixture {
    BookVm internal constant vm = BookVm(address(uint160(uint256(keccak256("hevm cheat code")))));
    OptionBook internal book;
    OptionLens internal lens;
    ClearingHouse internal house;
    TestCoin internal btc;
    TestCoin internal cash;
    TestFixing internal feed;
    MockPositions internal npm;
    address internal constant alice = address(0xA11CE);
    address internal constant bob = address(0xB0B);
    address internal constant chris = address(0xC001);
    address internal constant dan = address(0xDAD);
    uint64 internal expiry;
    uint64 internal deadline;
    uint128 internal constant INITIAL = 10_000_000e6;

    function setUp() public virtual {
        vm.warp(1_800_000_000);
        expiry = uint64(block.timestamp + 1 days);
        deadline = uint64(block.timestamp + 1 hours);
        btc = new TestCoin(8);
        cash = new TestCoin(6);
        feed = new TestFixing();
        npm = new MockPositions(btc, cash);
        book = new OptionBook(
            IPositionManager(address(npm)), IToken(address(btc)), IToken(address(cash)), IFixing(address(feed))
        );
        house = book.clearing();
        lens = new OptionLens(book);
        fund(alice);
        fund(bob);
        fund(chris);
        fund(dan);
    }

    function fund(address owner) internal {
        cash.mint(owner, INITIAL);
        vm.prank(owner);
        cash.approve(address(book), type(uint256).max);
    }

    function spec(bool isCall) internal view returns (Series memory) {
        return Series(expiry, 80_000e6, isCall);
    }

    function key(bool isCall) internal view returns (bytes32) {
        return OptionMath.key(spec(isCall));
    }

    function request(Side side, bool isCall, uint32 lots, uint64 price) internal view returns (Request memory) {
        return Request(spec(isCall), side, price, lots, deadline, 0, 0, address(0));
    }

    function write(address who, bool isCall, uint32 lots, uint64 price) internal returns (Request memory r) {
        r = request(Side.Write, isCall, lots, price);
        r.liquidityPerLot = OptionMath.collateral(r.series, 1) + 1;
        vm.prank(who);
        r.tokenId = npm.open(isCall, r.liquidityPerLot * lots, address(book));
    }

    function post(address who, Request memory r) internal returns (uint256 id) {
        vm.prank(who);
        (id,) = book.submit(r, new uint256[](0), Policy.Limit);
    }

    function one(uint256 id) internal pure returns (uint256[] memory ids) {
        ids = new uint256[](1);
        ids[0] = id;
    }

    function take(address who, Request memory r, uint256 id) internal {
        vm.prank(who);
        book.submit(r, one(id), Policy.FillOrKill);
    }

    function issue(bool isCall, uint32 lots) internal returns (OptionReserve v) {
        uint256 id = post(alice, write(alice, isCall, lots, 3000e6));
        take(bob, request(Side.Bid, isCall, lots, 3000e6), id);
        v = house.vault(key(isCall));
    }
}
