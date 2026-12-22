// SPDX-License-Identifier: UNLICENSED
pragma solidity 0.8.28;

import {IToken} from "../interfaces/IToken.sol";
import {ITermMarket} from "../interfaces/ITermMarket.sol";

/// @dev Only standard, boolean-returning quote tokens are supported. Check both legs.
library ExactTransfer {
    function move(IToken token, address from, address to, uint128 amount) internal {
        if (amount == 0) return;
        uint256 debit = token.balanceOf(from);
        uint256 credit = token.balanceOf(to);
        bool ok = from == address(this) ? token.transfer(to, amount) : token.transferFrom(from, to, amount);
        if (!ok || debit < amount || token.balanceOf(from) != debit - amount || token.balanceOf(to) != credit + amount)
        {
            revert ITermMarket.TransferMismatch();
        }
    }
}
