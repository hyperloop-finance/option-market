# Hyperloop Option Market

**BTC / USDC European options funded by single-sided Uniswap v3 positions. Test assets only.**

[Read the research paper (PDF)](whitepaper/Hyperloop%20-%20Term%20Liquidity%20Options%20-%20Research%20v1.pdf) · [Awakening contracts](https://github.com/hyperloop-finance/awakening-contracts) · [Hyperloop Finance](https://www.hyperloop-fi.xyz/)

## European option book · V2

The [exchange guide](contracts/EXCHANGE.md) describes the two-sided book, partial fills, escrow, transferable long exposure and expiry claims. A TLO put removes strike × size in USDC from the LP at issuance. A covered call removes the full underlying quantity in BTC. Premium is always paid in USDC. Each series has its own reserve. The simulated index and future fixings are public. V1 remains separate and callable.

## Contracts

The public [Foundry project](contracts/) lives alongside the whitepaper. See the [contract guide](contracts/README.md) for settlement rules, assumptions and risks. To run the contract checks with Foundry 1.7.1, Python 3 and npm, start at the repository root.

```sh
cd contracts
forge fmt --check
forge test -vv
python3 integration/uniswap.py
```

## Original put market · V1 · 2026-12-21

Contracts were built from [fb14e62](https://github.com/hyperloop-finance/option-market-contract/commit/fb14e6209b489693771dc211209d01bb6dbee041). Markets use separate v3 deployments and the same permissionless test assets as Awakening. Funds have no monetary value. The deterministic expiry price is **50,000 tUSDC per BTC** for every maturity.

| Chain | Market | Release record |
| --- | --- | --- |
| Arbitrum Sepolia · 421614 | [0x392c591b618e3a4b8094bb724b210e0f3e2fcd99](https://sepolia.arbiscan.io/address/0x392c591b618e3a4b8094bb724b210e0f3e2fcd99) | [Addresses and transactions](deployments/421614.json) |
| Robinhood Testnet · 46630 | [0x76280752b9e2ffc2a043bce0dbc97fe813135554](https://explorer.testnet.chain.robinhood.com/address/0x76280752b9e2ffc2a043bce0dbc97fe813135554) | [Addresses and transactions](deployments/46630.json) |

With the original private checkouts below, run `./backend/ops/testnets.sh` and open [the testnet app](http://127.0.0.1:3189). Connect an injected wallet with test ETH on the selected network. Faucet mints 1,000 tUSDC, tBTC or tUSDT per request. Use tUSDC to buy a put or deposit 900 into a v3 NFT to write a put. tUSDT is for faucet testing only. Both markets launched with one 0.01 BTC put at an 80,000 strike, a 30 tUSDC premium, a seven-day offer window and a 30-day maturity. Anyone may fill an open offer once.

## Original implementation and local demo

This release implements the Uniswap v3 design in the paper. It includes writer-authorized listings, atomic liquidity withdrawal and premium transfer, a dedicated vault per fill, fixed-maturity settlement and separate buyer and writer claims. Each offer fills once in full. The market accepts single-sided quote principal. Moving capital out of a position ends its participation in the pool until the owner independently redeposits it.

The market deploys a shared settlement contract and creates an immutable vault for each fill. All strikes at a given maturity share the recorded price. Public listings remain available in the app. The [contract API](contracts/src/interfaces/ITermMarket.sol) also accepts a private signed quote from a writer. The [loan coverage lens](contracts/src/periphery/LoanCoverageLens.sol) checks matching terms but does not assign a put to a loan.

| Local directory | Repository | Verified revision |
| --- | --- | --- |
| [`contracts/`](contracts/) | Public · this repository | [Same revision as this checkout](contracts/README.md) |
| `backend/` | Private | [`cf4a449b0b29ad2a48bd80962b0eca1c182fcc5a`](https://github.com/hyperloop-finance/option-market-backend/commit/cf4a449b0b29ad2a48bd80962b0eca1c182fcc5a) |
| `frontend/` | Private | [`6b8ae02b90b660abf9c6a26deaad2a22aae22faf`](https://github.com/hyperloop-finance/option-market-frontend/commit/6b8ae02b90b660abf9c6a26deaad2a22aae22faf) |

The frontend and backend are independent private checkouts. This repository includes the contracts and research. Access to both private repositories is required for the full app. From a fresh clone of this repository with Foundry 1.7.1, Java 21, Node 22+, pnpm 9.14.4, npm, curl and Python 3 installed, run the following commands.

```sh
git clone https://github.com/hyperloop-finance/option-market-backend.git backend
git -C backend checkout --detach cf4a449b0b29ad2a48bd80962b0eca1c182fcc5a
git clone https://github.com/hyperloop-finance/option-market-frontend.git frontend
git -C frontend checkout --detach 6b8ae02b90b660abf9c6a26deaad2a22aae22faf
./backend/ops/local.sh
```

With both private checkouts already present, run only the final command. Open [the local market](http://127.0.0.1:3187). Choose Writer and inspect NFT 9 to offer a put, then switch to Buyer and select Buy put in the market table to review the payoff and purchase it. Under Settlement, example #7 shows a 1 BTC put with an 80,000 strike, a 3,000 premium and a 50,000 fixing. The buyer receives 30,000 USDC and the writer reclaims 50,000 USDC. The premium was paid at fill.

The stack runs official v3 factory, pool and NFT manager bytecode on a disposable Anvil chain. Tokens, accounts and the fixed 50,000 price are local fixtures. Ctrl+C discards the chain. The public testnets are separate from this local demo. No independent audit has taken place. The direct-feed adapter can leave reserves locked if suitable rounds are unavailable. Loan attribution, Aave, perps and other products remain research topics.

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

Each participant would opt in. Only assets transferred into a dedicated reserve would count toward its coverage. None of these integrations is live.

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
