// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.28;

import {IPositionManager} from "../src/interfaces/IUniswapV3.sol";

/// @dev Local-only test assets. No faucet authority, no economic value.
contract TestCoin {
    uint8 public immutable decimals;
    mapping(address => uint256) public balanceOf;
    mapping(address => mapping(address => uint256)) public allowance;

    constructor(uint8 d) {
        decimals = d;
    }

    function faucet() external {
        mint(msg.sender, 1000 * 10 ** decimals);
    }

    function mint(address to, uint256 n) public {
        balanceOf[to] += n;
    }

    function burn(address from, uint256 n) external {
        balanceOf[from] -= n;
    }

    function approve(address to, uint256 n) external returns (bool) {
        allowance[msg.sender][to] = n;
        return true;
    }

    function transfer(address to, uint256 n) external returns (bool) {
        balanceOf[msg.sender] -= n;
        balanceOf[to] += n;
        return true;
    }

    function transferFrom(address from, address to, uint256 n) external returns (bool) {
        allowance[from][msg.sender] -= n;
        balanceOf[from] -= n;
        balanceOf[to] += n;
        return true;
    }
}

/// @dev Same selectors as v3. One fixture liquidity unit releases one quote atom.
contract TestPositions {
    address immutable base;
    TestCoin immutable cash;
    bool immutable first;
    mapping(uint256 => address) public ownerOf;
    mapping(uint256 => uint128) public liquidity;
    mapping(uint256 => uint128) public owed;
    mapping(uint256 => address) public getApproved;
    uint256 public count;
    bool public inRange;
    bool public shortPay;
    bool public mixed;
    address public callback;

    constructor(address b, TestCoin y) {
        base = b;
        cash = y;
        first = address(y) < b;
    }

    function open(uint128 units) external returns (uint256 id) {
        id = ++count;
        ownerOf[id] = msg.sender;
        liquidity[id] = units;
        cash.mint(address(this), units);
    }

    function approve(address to, uint256 id) external {
        require(msg.sender == ownerOf[id]);
        getApproved[id] = to;
    }

    function isApprovedForAll(address, address) external pure returns (bool) {
        return false;
    }

    function factory() external view returns (address) {
        return address(this);
    }

    function getPool(address, address, uint24) external view returns (address) {
        return address(this);
    }

    function slot0() external view returns (uint160, int24, uint16, uint16, uint16, uint8, bool) {
        return (1, inRange ? int24(0) : first ? int24(-200) : int24(200), 0, 0, 0, 0, true);
    }

    function positions(uint256 id)
        external
        view
        returns (uint96, address, address, address, uint24, int24, int24, uint128, uint256, uint256, uint128, uint128)
    {
        return (
            0,
            address(0),
            first ? address(cash) : base,
            first ? base : address(cash),
            3000,
            -100,
            100,
            liquidity[id],
            0,
            0,
            first ? owed[id] : 0,
            first ? 0 : owed[id]
        );
    }

    function decreaseLiquidity(IPositionManager.DecreaseLiquidityParams calldata p)
        external
        payable
        returns (uint256, uint256)
    {
        require(getApproved[p.tokenId] == msg.sender && block.timestamp <= p.deadline);
        liquidity[p.tokenId] -= p.liquidity;
        owed[p.tokenId] += p.liquidity;
        uint128 extra = mixed ? 1 : 0;
        return first ? (p.liquidity, extra) : (extra, p.liquidity);
    }

    function collect(IPositionManager.CollectParams calldata p) external payable returns (uint256, uint256) {
        require(getApproved[p.tokenId] == msg.sender);
        uint128 n = first ? p.amount0Max : p.amount1Max;
        owed[p.tokenId] -= n;
        if (callback != address(0)) {
            (bool ok, bytes memory reason) = callback.call(abi.encodeWithSignature("fill(uint256)", 1));
            require(!ok && bytes4(reason) == bytes4(keccak256("Reentered()")));
        }
        cash.transfer(p.recipient, shortPay ? n - 1 : n);
        return first ? (n, uint128(0)) : (uint128(0), n);
    }

    function faults(bool inside, bool short, bool mixedAssets, address reenter) external {
        inRange = inside;
        shortPay = short;
        mixed = mixedAssets;
        callback = reenter;
    }

    function fees(uint256 id, uint128 value) external {
        owed[id] += value;
        cash.mint(address(this), value);
    }
}

contract TestFixing {
    bool public unavailable;

    function pause(bool value) external {
        unavailable = value;
    }
    uint128 public price = 50000e6;

    function set(uint128 value) external {
        price = value;
    }

    function priceAt(uint64, uint80) external view returns (uint128) {
        require(!unavailable);
        return price;
    }
}

/// @dev For the walkthrough only. Every maturity has a known synthetic fixing.
contract ScenarioFixing {
    function priceAt(uint64 maturity, uint80 round) external view returns (uint128) {
        require(block.timestamp >= maturity && round == 1);
        return 50000e6;
    }
}
