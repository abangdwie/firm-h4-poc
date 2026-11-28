# FiRM H4 — Proof of Concept

Foundry fork test reproducing the finding **"Fully-repaid borrowers are
permanently unable to borrow again on markets whose BorrowController is
not a DBR minter"** (Inverse Finance, FiRM fixed-rate lending, Ethereum
mainnet).

Severity assessed as **Low**: no funds are lost or locked (collateral can
still be withdrawn), the three affected markets are currently
`borrowPaused`, and the fix is a one-line governance action
(`DBR.addMinter`). The finding is a **2023 mitigation that stopped being
active on three markets after a 2026 governance cleanup** — not a newly
discovered DBR bug.

## What it proves

On a mainnet fork at block **26514979**:

- Borrow 5,000 DOLA in the sFRAX market (100,000 sFRAX collateral),
  repay in full, then borrow again → reverts with
  `Denied by borrow controller`. Still blocked after +365 days.
- Identical scenario on the CRV market (whose BorrowController **is** a
  DBR minter) → second borrow **succeeds**.

Root cause: `BorrowController.borrowAllowed()` checks a stale
`lastUpdated` before `accrueDueTokens()` runs, and `accrueDueTokens()`
is a no-op at zero debt — so a fully-repaid borrower can never borrow
again on a market whose BorrowController is not a DBR minter. Affected
live markets: sFRAX, crvUSD-DOLA-Convex, crvUSD-DOLA-Yearn
(BorrowController `0xeebe…`).

## Run it

```bash
forge install foundry-rs/forge-std --no-commit
forge test
```

Expected: **4 passed, 0 failed** (Foundry 1.9.0). The fork uses
`https://eth.drpc.org` (see `foundry.toml`, `mainnet` endpoint).

## Files

- `test/H4PoC.t.sol` — the Foundry test (4 tests: main sFRAX scenario,
  CRV control, 30-day variant, trace scenario)
- `POC.md` — full write-up: reproduction, evidence, root cause with
  file/line references, severity analysis, limitations
- `forge-test.log` — final test output (4 passed)
- `forge-trace-victim.log` — `-vvvv` trace of the main scenario
- `foundry.toml`, `remappings.txt` — Foundry config

## Notes

- Local fork only. No mainnet transaction, no real funds, no wallet or
  key involved in producing this PoC.
- Two fork-only state changes were needed to reproduce (disclosed in
  `POC.md`): unpausing the sFRAX market via a governance prank, and
  funding the market with 500,000 DOLA. Neither changes the mechanism
  under test.
- Built as evidence for a Mantis bug bounty report on Inverse Finance.
