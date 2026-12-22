// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.28;
import {TermMarket} from "../src/TermMarket.sol";
import {IPositionManager} from "../src/interfaces/IUniswapV3.sol";
import {IToken} from "../src/interfaces/IToken.sol";
import {IFixing} from "../src/interfaces/IFixing.sol";
import {TestCoin, TestFixing} from "../test/Fixtures.sol";

interface V3Manager is IPositionManager {
    struct Mint {
        address token0;
        address token1;
        uint24 fee;
        int24 tickLower;
        int24 tickUpper;
        uint256 amount0Desired;
        uint256 amount1Desired;
        uint256 amount0Min;
        uint256 amount1Min;
        address recipient;
        uint256 deadline;
    }
    function createAndInitializePoolIfNecessary(address, address, uint24, uint160) external payable returns (address);
    function mint(Mint calldata) external payable returns (uint256, uint128, uint256, uint256);
    function approve(address, uint256) external;
}

interface TestRunner {
    function warp(uint256 time) external;
    function readFileBinary(string calldata) external view returns (bytes memory);
    function etch(address, bytes calldata) external;
    function prank(address) external;
}

contract UniswapIntegration {
    TestRunner constant vm = TestRunner(address(uint160(uint256(keccak256("hevm cheat code")))));

    function deploy(bytes memory code) private returns (address a) {
        assembly ("memory-safe") { a := create(0, add(code, 32), mload(code)) }
        require(a.code.length != 0);
    }

    function testQuoteIsToken0() external {
        exercise(address(type(uint160).max));
    }

    function testQuoteIsToken1() external {
        exercise(address(0x1100));
    }

    function exercise(address base) private {
        vm.etch(base, address(new TestCoin(8)).code);
        TestCoin quote = new TestCoin(6);
        address factory = deploy(vm.readFileBinary("cache/upstream/UniswapV3Factory.bin"));
        V3Manager manager = V3Manager(
            deploy(
                bytes.concat(
                    vm.readFileBinary("cache/upstream/NonfungiblePositionManager.bin"),
                    abi.encode(factory, address(1), address(2))
                )
            )
        );
        TermMarket market = new TermMarket(manager, base, IToken(address(quote)), IFixing(address(new TestFixing())));
        bool first = address(quote) < base;
        (address a, address b) = first ? (address(quote), base) : (base, address(quote));
        manager.createAndInitializePoolIfNecessary(a, b, 3000, uint160(1 << 96));
        quote.mint(address(this), 100000e6);
        quote.approve(address(manager), 100000e6);
        (uint256 id, uint128 liq,,) = manager.mint(
            V3Manager.Mint(
                a,
                b,
                3000,
                first ? int24(600) : int24(-1200),
                first ? int24(1200) : int24(-600),
                first ? 100000e6 : 0,
                first ? 0 : 100000e6,
                0,
                0,
                address(this),
                block.timestamp
            )
        );
        manager.decreaseLiquidity(IPositionManager.DecreaseLiquidityParams(id, liq / 20, 0, 0, block.timestamp));
        (,,,,,,,,,, uint128 x, uint128 y) = manager.positions(id);
        uint128 prior = first ? x : y;
        require(prior > 0);
        manager.approve(address(market), id);
        uint128 reduction = liq * 85 / 100;
        uint256 offer = market.list(
            id,
            reduction,
            1e8,
            80000e6,
            3000e6,
            uint64(block.timestamp + 90 days),
            uint64(block.timestamp + 1 days),
            address(0)
        );
        address buyer = address(0xBEEF);
        quote.mint(buyer, 3000e6);
        vm.prank(buyer);
        quote.approve(address(market), 3000e6);
        uint256 writerStart = quote.balanceOf(address(this));
        vm.prank(buyer);
        market.fill(offer);
        (,,,,,,, uint128 rest,,, uint128 xAfter, uint128 yAfter) = manager.positions(id);
        require(manager.ownerOf(id) == address(this) && rest == liq - liq / 20 - reduction);
        require((first ? xAfter : yAfter) >= prior && quote.balanceOf(address(market.vaultOf(offer))) == 80000e6);
        require(quote.balanceOf(address(this)) == writerStart + 3000e6 && quote.balanceOf(address(market)) == 0);
        vm.warp(market.order(offer).maturity);
        market.finalizePrice(offer, 1);
        market.allocate(offer);
        market.claim(offer, first);
        market.claim(offer, !first);
        require(quote.balanceOf(address(this)) == writerStart + 53000e6 && quote.balanceOf(buyer) == 30000e6);
        require(market.locked() == 0 && quote.balanceOf(address(market.vaultOf(offer))) == 0);
        (,,,,,,, uint128 finalRest,,, uint128 final0, uint128 final1) = manager.positions(id);
        require(finalRest == rest && final0 == xAfter && final1 == yAfter);
    }
}
