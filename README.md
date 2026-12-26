# Hyperloop Option Market

**BTC / USDC European options funded by single-sided Uniswap v3 positions. Test assets only.**

[Read the research paper (PDF)](whitepaper/Hyperloop%20-%20Term%20Liquidity%20Options%20-%20Research%20v1.pdf) · [Awakening contracts](https://github.com/hyperloop-finance/awakening-contracts) · [Hyperloop Finance](https://www.hyperloop-fi.xyz/)

## European option book · V2

The [exchange guide](contracts/EXCHANGE.md) describes the two-sided book, partial fills, escrow, transferable long exposure and expiry claims. A TLO put removes strike × size in USDC from the LP at issuance. A covered call removes the full underlying quantity in BTC. Premium is always paid in USDC. Each series has its own reserve. [Chainlink BTC/USD](contracts/CHAINLINK.md) determines settlement on the new testnet books. Premiums come from the order book. The local Anvil simulation and earlier releases remain separate.

## Chainlink testnets · 2026-12-26

The contracts were built from [b17b32b](https://github.com/hyperloop-finance/option-market-contract/commit/b17b32be7b41f8aa2cf2f9ad151071029d942efe). Open the [hosted trading desk](https://app.hyperloop-fi.xyz/option) or choose a network below. Use test assets only.

| Network | OptionBook | Settlement adapter | Release record |
| --- | --- | --- | --- |
| [Arbitrum Sepolia · 421614](https://app.hyperloop-fi.xyz/option?chainId=421614) | [0x1429f9d8e7bd4bc6e57e41e58aac380f1c188e88](https://arbitrum-sepolia.blockscout.com/address/0x1429f9d8e7bd4bc6e57e41e58aac380f1c188e88) | [Chainlink BTC/USD](https://arbitrum-sepolia.blockscout.com/address/0xb99732fa58b08a1f5a5e7fb6aa23771ee1209056) | [Contracts and transactions](deployments/chainlink/421614.json) |
| [Robinhood Testnet · 46630](https://app.hyperloop-fi.xyz/option?chainId=46630) | [0x5b6d0d981b32e13efeb2d6e4b6aa67eb96b2c0a1](https://explorer.testnet.chain.robinhood.com/address/0x5b6d0d981b32e13efeb2d6e4b6aa67eb96b2c0a1) | [CCIP receiver](https://explorer.testnet.chain.robinhood.com/address/0xf36cd5c414acb904942d31b4def24be4294923f9) | [Contracts and transactions](deployments/chainlink/46630.json) |

Each network opened with 132 demo orders on 54 series. The nine strikes range from 43,000 to 55,000. Expiries are 28 December 2026, 3 January 2027 and 24 January 2027 at 08:00 UTC. Quotes are finite and can expire or fill. These test markets have no independent audit.

One test USDC counts as one USD. The first valid BTC/USD round at or after expiry fixes all strikes and both wings. The adjacent rounds must bracket expiry within one hour each. For Robinhood, anyone can pay the test ETH fee to relay that round from Arbitrum via Chainlink CCIP. Open Settlement and select **Relay via CCIP** if no report has arrived. Delivery precedes settlement and claims. A feed outage, missing round or failed delivery can lock funds indefinitely. See [oracle checks and limitations](contracts/CHAINLINK.md).

### Verified settlement

On 26 December 2026 at 13:26 UTC, one 0.001 tBTC call and one 0.001 tBTC put expired at a 49,000 strike on each network. The adjacent Chainlink rounds were timestamped 13:23:54 and 13:26:23 UTC. Both books fixed at **49,325.68 USD**. The [CCIP message](https://ccip.chain.link/msg/0xd33743da0b08ef138869b12081911c846a05c642ea6f3c3ddd0b6cc2546ae3a1) took 19 minutes and 27 seconds to reach [Robinhood](https://explorer.testnet.chain.robinhood.com/tx/0x6d29db78fc1aa8d55cded3d47d5fab631097239aa1e878c1f510a63f95a263fc).

| Per network | Buyer received | Writer received | Outstanding |
| --- | ---: | ---: | ---: |
| Call | 0.00000661 tBTC | 0.00099339 tBTC | 0 |
| Put | 0 tUSDC | 49 tUSDC | 0 |

The table excludes the 0.02 tUSDC premium per fill and network fees. See the [fills, round data and four pairs of claims](deployments/chainlink/verification.json), the buyer receipts on [Arbitrum](https://arbitrum-sepolia.blockscout.com/tx/0x37ef6241d6a7a586b738344830c9b1c5ecbd25592ab29925131a5559f6a594bd) and [Robinhood](https://explorer.testnet.chain.robinhood.com/tx/0xcbc088cbd0414523db4d52d2483ce5a9fdb1f8e89a6754ed733dad932abcfec1), or the [delivery panel](https://app.hyperloop-fi.xyz/option?chainId=421614&relay=1798291560).

## Simulated V2 archive

Existing approvals, orders and positions stay with the original books. The UI provides cancellation, release and claims for those positions.

The original V2 deployment used [c381cf1](https://github.com/hyperloop-finance/option-market-contract/commit/c381cf1c12e4eda378bbcd979ae90913be6ed4b9).

| Network | V2 option book | Release record |
| --- | --- | --- |
| [Arbitrum Sepolia · 421614](https://app.hyperloop-fi.xyz/option?chainId=421614&archive=1) | [0xcfa29ba47b5bd7e1e808868bb46f33b49e77bf58](https://sepolia.arbiscan.io/address/0xcfa29ba47b5bd7e1e808868bb46f33b49e77bf58) | [Contracts and transactions](deployments/v2/421614.json) |
| [Robinhood Testnet · 46630](https://app.hyperloop-fi.xyz/option?chainId=46630&archive=1) | [0x1112e1e7a4d95392421704530e60d113e5b9833e](https://explorer.testnet.chain.robinhood.com/address/0x1112e1e7a4d95392421704530e60d113e5b9833e) | [Contracts and transactions](deployments/v2/46630.json) |

Each market opened with 132 orders across 54 contracts. The first three expiries are 27 December 2026, 2 January 2027 and 23 January 2027 at 08:00 UTC. Quotes can fill or expire. The simulated BTC index moves between 76,000 and 84,000 over a six-hour cycle. Each of these expiries fixes at **81,333.333333 tUSDC per BTC**. The archived books keep this simulated fixing after the Chainlink release.

## Contracts

The public [Foundry project](contracts/) lives alongside the whitepaper. See the [contract guide](contracts/README.md) for settlement rules, assumptions and risks. To run the contract checks with Foundry 1.7.1, Python 3 and npm, start at the repository root.

```sh
cd contracts
forge fmt --check
forge test -vv
python3 -B script/test_chainlink.py
python3 integration/uniswap.py
```

## Original put market · V1 · 2026-12-21

Contracts were built from [fb14e62](https://github.com/hyperloop-finance/option-market-contract/commit/fb14e6209b489693771dc211209d01bb6dbee041). Markets use separate v3 deployments and the same permissionless test assets as Awakening. Funds have no monetary value. The deterministic expiry price is **50,000 tUSDC per BTC** for every maturity.

| Chain | Market | Release record |
| --- | --- | --- |
| Arbitrum Sepolia · 421614 | [0x392c591b618e3a4b8094bb724b210e0f3e2fcd99](https://sepolia.arbiscan.io/address/0x392c591b618e3a4b8094bb724b210e0f3e2fcd99) | [Addresses and transactions](deployments/421614.json) |
| Robinhood Testnet · 46630 | [0x76280752b9e2ffc2a043bce0dbc97fe813135554](https://explorer.testnet.chain.robinhood.com/address/0x76280752b9e2ffc2a043bce0dbc97fe813135554) | [Addresses and transactions](deployments/46630.json) |

Use [Legacy puts](https://app.hyperloop-fi.xyz/option/legacy) for the original offers and claims. V1 and V2 approvals and balances are separate. Both V1 markets launched with one 0.01 BTC put at an 80,000 strike, a 30 tUSDC premium, a seven-day offer window and a 30-day maturity. Anyone may fill an open offer once.

### Original implementation

This release implements the Uniswap v3 design in the paper. It includes writer-authorized listings, atomic liquidity withdrawal and premium transfer, a dedicated vault per fill, fixed-maturity settlement and separate buyer and writer claims. Each offer fills once in full. The market accepts single-sided quote principal. Moving capital out of a position ends its participation in the pool until the owner independently redeposits it.

The market deploys a shared settlement contract and creates an immutable vault for each fill. All strikes at a given maturity share the recorded price. Public listings remain available in the app. The [contract API](contracts/src/interfaces/ITermMarket.sol) also accepts a private signed quote from a writer. The [loan coverage lens](contracts/src/periphery/LoanCoverageLens.sol) checks matching terms but does not assign a put to a loan.

## Local and testnet apps

| Local directory | Repository | Verified revision |
| --- | --- | --- |
| [`contracts/`](contracts/) | Public · this repository | [Same revision as this checkout](contracts/README.md) |
| `backend/` | Private | [`f5b7788ffea1b7888ca80ef52c74f88eee2e0e86`](https://github.com/hyperloop-finance/option-market-backend/commit/f5b7788ffea1b7888ca80ef52c74f88eee2e0e86) |
| `frontend/` | Private | [`9d6238c139e417dfb8556383717603ea718bee08`](https://github.com/hyperloop-finance/option-market-frontend/commit/9d6238c139e417dfb8556383717603ea718bee08) |

The frontend and backend are independent private checkouts. This repository includes the contracts and research. Access to both private repositories is required for the full app. From a fresh clone of this repository with Foundry 1.7.1, Java 21, Node 22+, pnpm 9.14.4, npm, curl and Python 3 installed, run the following commands.

```sh
git clone https://github.com/hyperloop-finance/option-market-backend.git backend
git -C backend checkout --detach f5b7788ffea1b7888ca80ef52c74f88eee2e0e86
git clone https://github.com/hyperloop-finance/option-market-frontend.git frontend
git -C frontend checkout --detach 9d6238c139e417dfb8556383717603ea718bee08
./backend/ops/local.sh
```

If both private revisions are already present, run only the last command. Open [the local desk](http://127.0.0.1:3187). No browser wallet is required. Select an ask to buy, review the premium and confirm. Open Positions to sell a long into a bid. Use Liquidity to mint a single-sided NFT and write against its principal. Builder models up to eight contracts at one expiry. Each order requires its own review and execution.

The local script runs upstream v3 factory, pool and NFT manager bytecode on a disposable Anvil chain. Ctrl+C discards that chain. The [local V1 settlement example](http://127.0.0.1:3187/legacy) uses a 50,000 fixing. The V1 direct-feed adapter can leave reserves locked if suitable rounds are unavailable.

To run the testnet desk locally, run `./backend/ops/testnets.sh` in a separate terminal. Open [the testnet desk](http://127.0.0.1:3191). A browser wallet and test ETH on the selected chain are required to transact. Faucet mints 1,000 tUSDC, tBTC or tUSDT per request. Use tUSDC to pay premium or fund a put and tBTC to fund a call. tUSDT is for faucet testing only.

## Where demand comes from

- **Awakening loans** need a put matched to the collateral, loan amount and maturity.
- **On-chain collar loans** would add a call that the borrower sells to offset part of the put premium.
- **Spot and perpetual positions** could use the same market to buy puts or calls tailored to the size and duration of a hedge.

## Where liquidity could come from

Our first proposal, **Term Liquidity Options (TLO)**, lets Uniswap v3 liquidity providers commit capital to write fixed-maturity puts. The linked research paper covers this design. Other sources are exploratory.

| Potential participants | Research question |
| --- | --- |
| Uniswap v3 LPs | How can a provider move part of a position into a dedicated put reserve and earn a premium? |
| Aave suppliers | How much supplied capital could a participant withdraw and commit after accounting for outstanding debt and available liquidity? |
| Hyperliquid liquidity providers | When could a vault participant withdraw capital for option reserves, given lockups and changes in vault equity? |

Each participant would opt in. Only assets transferred into a dedicated reserve would count toward its coverage. The V2 testnets support Uniswap v3. Lending and perpetual sources remain research topics.

## How Uniswap LP capital supplies protection

1. **Commit LP capital.** A liquidity provider authorizes a designated portion of an eligible Uniswap v3 position to be withdrawn using existing Uniswap interfaces, without modifying Uniswap contracts.
2. **Lock the protection reserve.** The withdrawn quote assets enter a segregated reserve sized to cover the put's maximum payout. The committed capital leaves active market making and cannot be withdrawn or reused during the protection term.
3. **Earn an upfront premium.** The LP becomes the put writer, receives the premium and accepts the downside risk. The protection buyer receives a fixed-maturity put claim.
4. **Settle onchain.** At maturity, the reserve pays the buyer according to the agreed settlement price, and the LP receives the residual reserve.

The construction reuses **existing LP capital and provider relationships**. The proposed payout contract and dedicated reserve convert the committed assets into fixed-maturity protection. The same capital is not simultaneously active Uniswap liquidity and fully available option collateral.

## Planned lending integration

- Match each put's underlying asset, notional, strike and maturity to the loan's protection requirements.
- Attribute option coverage to loans through Hyperloop Awakening's Put Attribution Token (PAT) layer.
- Make reserve coverage and protection terms verifiable before loan origination.
- Integrate option redemption with loan settlement.
- Complement external option venues with puts written by participating liquidity providers.

Full reserve coverage removes the need for the writer to top up margin or be liquidated to fund the specified payoff. Payment still depends on correct contracts, valid settlement prices, available reserve tokens and a functioning underlying chain. This is not an unconditional zero-loss guarantee or a claim of lower premiums or higher capital efficiency.

## Related work

- [Awakening whitepaper](https://github.com/hyperloop-finance/awakening-whitepaper) covers the loan payoff and the assumptions behind option attribution.
- [Uniswap v3 documentation](https://docs.uniswap.org/contracts/v3/overview) describes the liquidity positions this proposal would use.
