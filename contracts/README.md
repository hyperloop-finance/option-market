# Hyperloop Term Liquidity Options

For the two-sided order book, partial fills, covered calls and series reserves see the [V2 exchange guide](EXCHANGE.md). Both implementations are available in this repository.

## Original put market · V1

An immutable BTC / USDC European put market funded from single-sided Uniswap v3 positions. [Whitepaper](../whitepaper/Hyperloop%20-%20Term%20Liquidity%20Options%20-%20Research%20v1.pdf) · [Public interface](src/interfaces/ITermMarket.sol) · [Versioned ABIs](abi/)

**Research implementation.** Deployed on two public testnets only. No independent audit. Local and public fixtures use freely mintable tokens and a synthetic price. Do not use real assets.

## Module boundaries

```mermaid
flowchart LR
  Writer -->|list or EIP-712 offer| Market[TermMarket]
  Buyer -->|accept| Market
  Market -->|check signature and nonce| Intent[WriterIntent]
  Market -->|approved NFT| Adapter[UniswapV3Adapter]
  Adapter -->|decrease and collect| NPM[Uniswap v3 manager]
  NPM -->|quote principal| Vault[SeriesVault per fill]
  Buyer -->|premium at fill| Writer
  Market -->|record expiry once| Settlement[TermSettlement]
  Settlement -->|priceAt| Feed[Immutable fixing rule]
  Vault -->|read recorded price| Settlement
  Vault -->|put payout| Buyer
  Vault -->|residual| Writer
```

| Component | Responsibility and trust boundary |
| --- | --- |
| [TermMarket](src/TermMarket.sol) | Sole NFT operator and transaction entry point. Checks owner and approval on both listing and fill. Enforces deadlines, exact fills, buyer restrictions, nonce consumption and a shared reentrancy guard. |
| [WriterIntent](src/ratifiers/WriterIntent.sol) | Internal EIP-712 and ERC-1271 verification for private quotes. No authorized matcher, third-party payer or arbitrary payout address. |
| [UniswapV3Adapter](src/adapters/UniswapV3Adapter.sol) | Internal library compiled into the approved market. Verifies canonical pair, factory pool and range orientation. Reconciles principal, residual liquidity, ownership and prior amounts owed. |
| [SeriesVault](src/vault/SeriesVault.sol) | New immutable contract for each filled order. The position manager transfers quote directly here. No allowance, sweep, upgrade, admin, funding reuse or alternative withdrawal path. |
| [TermSettlement](src/settlement/TermSettlement.sol) | Created once by the market. Stores one round and price per maturity for all strikes in this market. Only the market can record a supported expiry. |
| [RoundFixing](src/RoundFixing.sol) | Reads the first eligible completed price at or after maturity. Checks its predecessor, time bounds and feed precision. |
| [PutMath](src/libraries/PutMath.sol), [ExactTransfer](src/libraries/ExactTransfer.sol), [EventsLib](src/libraries/EventsLib.sol) | Integer payoff, balance reconciliation and reconstructible order lifecycle. |
| [LoanCoverageLens](src/periphery/LoanCoverageLens.sol) | Optional read-only matched-loan admission check. No loan creation, pledge or PAT issuance. |

The separation draws on [Derive V2 OptionAsset](https://github.com/derivexyz/v2-core/blob/master/src/assets/OptionAsset.sol), [Matching](https://github.com/derivexyz/v2-matching/blob/master/src/Matching.sol), [TradeModule](https://github.com/derivexyz/v2-matching/blob/master/src/modules/TradeModule.sol) and [Awakening](https://github.com/hyperloop-finance/awakening-contracts/tree/ba688ed/src). These are architectural references. TLO keeps its own fully funded economics. No portfolio margin, liquidation, permissioned trade executor or mutable price rule is imported.

## Issuance and settlement

1. The writer approves one position NFT to the market. Approval alone cannot sell a put. Use `list` with an optional restricted buyer, or sign the private quote below. An on-chain listing has a unique ID and may be cancelled before fill. Only one outstanding listing per NFT can be active. Revoke unused approvals and cancel all outstanding authorizations before transferring an NFT. A previously issued offer can become executable again after ownership or approval changes.
2. The buyer calls `fill` or `fillSigned`. An immutable market pins the position manager, 8-decimal underlying, standard 6-decimal quote and fixing rule. The NFT must release only quote at execution. This release uses negotiated strikes under §2.1. It does not infer a vanilla option from the finite-width LP curve.
3. The adapter removes exactly the authorized liquidity. New principal must independently cover the maximum payout. The vault checks its balance increase against its own opening balance. Pre-existing donations, other vaults, prior fees and outstanding claims cannot substitute for missing principal. The owner's remaining NFT retains accrued fees and excess quote. A separate transfer pays the premium directly to the writer. Any failure rolls back the entire fill.
4. A market-local instrument ID groups equal strikes and maturities. `unsettledQuantity` includes filled units until allocation. Each order is its own indivisible economic series, with its own rounding and vault. The protocol never pools partial fills or rounds multiple fractional claims against one reserve.
5. Anyone may call `finalizePrice(id, round)` after maturity. All active vaults for that maturity then report `PriceFinalized`. Call `allocate(id)` once per order. The original `finalize(id, round)` combines both steps or reuses the cached observation. A later round hint cannot overwrite it. The original 16-word order tuple still reports Active until allocation, then Claimable and finally Closed. Use `vaultOf(id).phase()` for the intermediate state.
6. Anyone may trigger `claim(id, buyerSide)` in either order. Recipients are immutable. Even a zero entitlement needs its own acknowledgement. The controller tracks aggregate unpaid liabilities in `locked`. Exact reserves live in each vault, never in the controller. New versions must be deployed separately. Every fill pays extra deployment gas in exchange for independent custody.

## Signed private quotes

The EIP-712 domain uses name `Hyperloop TermMarket`, version `1`, current chain ID and the market address as verifyingContract. The market is the adapter address. The exact primary type is

```text
Offer(address writer,address buyer,uint256 tokenId,uint128 liquidity,uint128 quantity,uint128 strike,uint128 premium,uint64 maturity,uint64 deadline,uint256 nonce,address manager,address underlying,address quote,address settlementRule)
```

The first ten fields are the calldata tuple. The last four are the immutable manager, underlying, quote and oracle addresses. The named buyer must submit the transaction and receives the put. The writer receives both premium and residual. The deadline is exclusive for RFQ submission. Use `hashOffer` for an independent comparison. EOAs use 65-byte canonical signatures. Contract writers use ERC-1271. The first successful execution consumes the writer nonce. `invalidateNonce` cancels all private quotes sharing the same writer and nonce. Cancelling a public listing leaves private quotes unchanged. No off-chain order relay is included.

## Whitepaper accounting and limits

With q in base atoms and K and S in quote atoms per BTC, M = ceil(q K / 1e8), P = ceil(q max(K − S, 0) / 1e8), R = M − P. The 1 BTC example at K = 80,000 and S = 50,000 pays 30,000 USDC to the buyer and 50,000 to the LP. The LP has already received 3,000 in premium. No LP restoration is owed.

The loan lens checks the buyer contract, quantity, pair, maturity, oracle, actual funding and final debt plus a supplied loss bound against floor(q K / 1e8). A caller must verify the escrow implementation and prevent duplicate assignment across loans. The lens cannot establish sale proceeds, a grace period, escrow control or a valid economic loss bound.

The market trusts the pinned canonical v3 manager and standard non-rebasing, non-taxed tokens. Verify token identity, pool deployment, feed denomination, chain and dependency code before any deployment. The direct feed requires sequential time-ordered rounds and truncates prices to six decimals. Missing, stale, nonpositive, cross-phase or disputed data must fail closed. The source must signal a dispute by reverting. No fallback or dispute arbitrator exists. A recorded zero from a source explicitly supporting zero is distinct from a missing observation. Token freezes and oracle outages can leave funds locked indefinitely. Accidental deposits are unrecoverable.

## Checks

Use Foundry 1.7.1, Solidity 0.8.28, Python 3 and npm from this directory.

```sh
forge fmt --check
forge fmt --check integration/UniswapIntegration.t.sol
forge test -vv
python3 integration/uniswap.py
bash script/abi.sh --check
```

The integration runner verifies SHA-256 of v3-core 1.0.1 and v3-periphery 1.4.4 npm release archives. It deploys upstream factory, pool and NFT manager bytecode locally and tests both token orders, a prior uncollected withdrawal, partial LP removal and both claims. No fork endpoint is required. Run `bash script/abi.sh --write` after reviewing interface changes and sync consumer snapshots separately.

## Testnet release

See [Arbitrum Sepolia](../deployments/421614.json) and [Robinhood Testnet](../deployments/46630.json) for addresses, runtime hashes, block heights, transaction hashes and the exact source revision. The same test assets are available through Awakening. Only the test BTC / test USDC pool is used for TLO. Each network uses a dedicated upstream v3 factory, pool and NFT manager. The manager is ERC20-only for this demonstration. Native wrapping and NFT artwork are disabled. TestnetFixing accepts round 1 at or after maturity and always returns 50,000 quote units per BTC. This price is independent of the pool.

To rehearse the initial open offers without filling them publicly, run `python3 integration/testnet_fork.py` from this directory with Foundry installed. Each test forks the current chain into a temporary local Anvil. This fixture requires order 1 to be open and unexpired. It checks each faucet balance delta, buys the put, advances time and verifies both claims and the final liability.

The release tool `script/testnet.py` is for the designated test operator only. A new run creates a **new market**. Start from a clean verified checkout of pushed main, run the upstream integration suite and `forge build`, and supply the encrypted keystore and password file paths through TESTNET_KEYSTORE and TESTNET_PASSWORD_FILE. The only broadcast selectors are `--broadcast 421614` and `--broadcast 46630`. Save the generated `.local/<chainId>.json` record. If interrupted, reconcile any pending hash in the checkout's .local journal before resuming from the same commit. Never commit signing material.
