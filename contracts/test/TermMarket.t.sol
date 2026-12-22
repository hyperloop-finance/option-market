// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.28;
import {ITermMarket} from "../src/interfaces/ITermMarket.sol";
import {TermMarket} from "../src/TermMarket.sol";
import {IPositionManager} from "../src/interfaces/IUniswapV3.sol";
import {IToken} from "../src/interfaces/IToken.sol";
import {IFixing, IRounds} from "../src/interfaces/IFixing.sol";
import {RoundFixing} from "../src/RoundFixing.sol";
import {TestCoin, TestPositions, TestFixing} from "./Fixtures.sol";

interface Vm {
    function prank(address) external;
    function addr(uint256 key) external pure returns (address);
    function sign(uint256 key, bytes32 hash) external pure returns (uint8 v, bytes32 r, bytes32 s);
    function chainId(uint256) external;
    function computeCreateAddress(address deployer, uint256 nonce) external pure returns (address);
    function warp(uint256) external;
    function expectRevert(bytes4) external;
    function expectRevert() external;
    function etch(address, bytes calldata) external;
}

abstract contract MarketFixture {
    Vm constant vm = Vm(address(uint160(uint256(keccak256("hevm cheat code")))));
    TermMarket m;
    TestCoin cash;
    TestPositions npm;
    TestFixing feed;
    address constant buyer = address(88);
    uint64 constant t = 1_000_000;

    function setUp() public virtual {
        setupPair(address(0x10));
    }

    function setupPair(address base) internal {
        vm.warp(100);
        vm.etch(base, address(new TestCoin(8)).code);
        cash = new TestCoin(6);
        npm = new TestPositions(base, cash);
        feed = new TestFixing();
        m = new TermMarket(IPositionManager(address(npm)), base, IToken(address(cash)), IFixing(address(feed)));
        cash.mint(buyer, 10000e6);
        vm.prank(buyer);
        cash.approve(address(m), 10000e6);
    }

    function post(uint128 units) internal returns (uint256) {
        uint256 token = npm.open(100000e6);
        npm.approve(address(m), token);
        return m.list(token, units, 1e8, 80000e6, 3000e6, t, t - 1, buyer);
    }

    function buy(uint256 id) internal {
        vm.prank(buyer);
        m.fill(id);
    }
}

contract TermMarketTest is MarketFixture {
    function testFuzzCashConserved(uint128 price, bool reverse, bool buyerFirst) external {
        if (reverse) setupPair(address(type(uint160).max));
        uint256 id = post(85000e6);
        npm.fees(1, 42);
        buy(id);
        require(npm.owed(1) == 5000e6 + 42 && npm.liquidity(1) == 15000e6);
        require(cash.balanceOf(address(this)) == 3000e6 && m.locked() == 80000e6);
        vm.warp(t);
        feed.set(price);
        m.finalize(id, 1);
        m.claim(id, buyerFirst);
        vm.expectRevert(ITermMarket.WrongState.selector);
        m.claim(id, buyerFirst);
        m.claim(id, !buyerFirst);
        uint256 paid = price >= 80000e6 ? 0 : 80000e6 - price;
        require(cash.balanceOf(buyer) == 7000e6 + paid && cash.balanceOf(address(this)) == 83000e6 - paid);
        require(m.locked() == 0 && m.order(id).state == ITermMarket.State.Closed);
    }

    function testIsolationAndOrdering() external {
        uint256 a = post(80000e6);
        uint256 b = post(80000e6);
        buy(a);
        buy(b);
        vm.expectRevert(ITermMarket.WrongState.selector);
        m.finalize(a, 1);
        vm.expectRevert(ITermMarket.WrongState.selector);
        m.cancel(a);
        vm.warp(t);
        m.finalize(a, 1);
        m.claim(a, false);
        require(m.locked() == 110000e6);
        vm.expectRevert(ITermMarket.WrongState.selector);
        m.finalize(a, 1);
        m.claim(a, true);
        require(m.locked() == 80000e6 && m.order(b).state == ITermMarket.State.Active);
        require(m.page(1, 64).length == 2 && m.page(3, 1).length == 0);
    }

    function testCannotSubsidizeShortPrincipal() external {
        uint256 id = post(79999e6);
        npm.fees(1, 90000e6);
        cash.mint(address(m), 90000e6);
        vm.expectRevert(ITermMarket.Ineligible.selector);
        buy(id);
        require(npm.liquidity(1) == 100000e6 && npm.owed(1) == 90000e6 && m.locked() == 0);
    }

    function testTickChangedAndRollback() external {
        uint256 id = post(80000e6);
        npm.faults(true, false, false, address(0));
        vm.expectRevert(ITermMarket.Ineligible.selector);
        buy(id);
        npm.faults(false, false, true, address(0));
        vm.expectRevert(ITermMarket.Ineligible.selector);
        buy(id);
        npm.faults(false, true, false, address(0));
        vm.expectRevert(ITermMarket.TransferMismatch.selector);
        buy(id);
        require(npm.liquidity(1) == 100000e6 && m.order(id).state == ITermMarket.State.Open);
        npm.faults(false, false, false, address(m));
        buy(id);
    }

    function testPremiumFailureRevertsWithdrawal() external {
        uint256 id = post(80000e6);
        vm.prank(buyer);
        cash.approve(address(m), 0);
        vm.expectRevert();
        buy(id);
        require(m.locked() == 0 && npm.liquidity(1) == 100000e6 && m.listingOf(1) == 1);
    }

    function testIntent() external {
        uint256 id = post(80000e6);
        vm.expectRevert(ITermMarket.Unauthorized.selector);
        vm.prank(address(9));
        m.fill(id);
        vm.expectRevert(ITermMarket.Unauthorized.selector);
        vm.prank(buyer);
        m.cancel(id);
        m.cancel(id);
        vm.expectRevert(ITermMarket.WrongState.selector);
        buy(id);
        id = post(80000e6);
        vm.warp(t);
        vm.expectRevert(ITermMarket.WrongState.selector);
        buy(id);
    }

    function testOverflowRejected() external {
        vm.expectRevert(ITermMarket.BadTerms.selector);
        m.cost(type(uint128).max, type(uint128).max);
    }

    function testRounding() external view {
        require(m.cost(1, 1) == 1 && m.cost(100000001, 1) == 2 && m.cost(30000000, 1234567) == 370371);
    }
}

contract OracleTest {
    Vm constant vm = Vm(address(uint160(uint256(keccak256("hevm cheat code")))));

    function decimals() external pure returns (uint8) {
        return 8;
    }

    function getRoundData(uint80 r) external pure returns (uint80, int256, uint256, uint256, uint80) {
        return (r, r == 5 ? int256(-1) : int256(123456789), 0, 100 * r, r);
    }

    function testOnlyFreshBracketAllowed() external {
        RoundFixing f = new RoundFixing(IRounds(address(this)), 90);
        vm.warp(700);
        require(f.priceAt(150, 2) == 1234567);
        vm.expectRevert(RoundFixing.InvalidObservation.selector);
        f.priceAt(150, 3);
        vm.expectRevert(RoundFixing.InvalidObservation.selector);
        f.priceAt(101, 2);
        vm.expectRevert(RoundFixing.InvalidObservation.selector);
        f.priceAt(450, 5);
        vm.expectRevert(RoundFixing.InvalidObservation.selector);
        f.priceAt(750, 8);
    }
}
