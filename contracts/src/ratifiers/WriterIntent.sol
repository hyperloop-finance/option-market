// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.28;

import {ITermMarket} from "../interfaces/ITermMarket.sol";

interface IERC1271 {
    function isValidSignature(bytes32 digest, bytes calldata signature) external view returns (bytes4);
}

/// @dev Exact-fill RFQ. Domain binds chain and adapter. Terms also pin its dependencies.
/// The writer receives both premium and residual. The named buyer must call in person.
library WriterIntent {
    bytes32 internal constant DOMAIN =
        keccak256("EIP712Domain(string name,string version,uint256 chainId,address verifyingContract)");
    bytes32 internal constant TYPEHASH = keccak256(
        "Offer(address writer,address buyer,uint256 tokenId,uint128 liquidity,uint128 quantity,uint128 strike,uint128 premium,uint64 maturity,uint64 deadline,uint256 nonce,address manager,address underlying,address quote,address settlementRule)"
    );
    bytes32 private constant NAME = keccak256("Hyperloop TermMarket");
    bytes32 private constant VERSION = keccak256("1");

    function digest(
        ITermMarket.Offer calldata o,
        address manager,
        address underlying,
        address quote,
        address settlementRule
    ) internal view returns (bytes32) {
        bytes32 domain = keccak256(abi.encode(DOMAIN, NAME, VERSION, block.chainid, address(this)));
        // Every member is static. The ABI tuple encodes identically to its flattened fields.
        bytes32 terms = keccak256(abi.encode(TYPEHASH, o, manager, underlying, quote, settlementRule));
        return keccak256(abi.encodePacked(hex"1901", domain, terms));
    }

    function check(address signer, bytes32 hash, bytes calldata signature) internal view {
        if (signer == address(0)) revert ITermMarket.InvalidSignature();
        if (signer.code.length != 0) {
            if (IERC1271(signer).isValidSignature(hash, signature) != IERC1271.isValidSignature.selector) {
                revert ITermMarket.InvalidSignature();
            }
            return;
        }
        if (signature.length != 65) revert ITermMarket.InvalidSignature();
        bytes32 r = bytes32(signature[:32]);
        bytes32 s = bytes32(signature[32:64]);
        uint8 v = uint8(signature[64]);
        if (
            (v != 27 && v != 28) || uint256(s) > 0x7fffffffffffffffffffffffffffffff5d576e7357a4501ddfe92f46681b20a0
                || ecrecover(hash, v, r, s) != signer
        ) revert ITermMarket.InvalidSignature();
    }
}
