# ToolShare

Peer-to-peer tool rental with escrowed deposits. Owners list tools with a
refundable deposit and a daily rate; renters pay deposit + fee up front,
get the deposit back on return, and forfeit it only if they keep the tool
past the due date plus a 3-day grace period. One renter may hold at most
**5 concurrent rentals**, enforced by a hard on-chain cap.

## Why

- **No middleman, no trust assumption.** The deposit sits in the contract,
  not in the owner's wallet, so refunds do not depend on goodwill.
- **A cap that actually caps.** `require(currentRentals[renter] < 5)`
  rejects the 6th concurrent rental outright. Out-of-range requests
  revert; values are never clamped or rewritten to fit.
- **Bounded inputs everywhere.** Duration 1..30 days, deposit > 0 and
  <= 1 ether, exact payment (`deposit + dailyRate * durationDays`), so
  there is no over/under-payment ambiguity and no dust locked by mistake.
- **Pull payments.** Fees, refunds and forfeits accrue in
  `pendingWithdrawals` and are withdrawn by each account, keeping every
  state-changing path free of external calls except `withdraw()` itself
  (which is reentrancy-guarded and zeroes the balance first).

## Cap discrepancy note

The steward report said the guard `if (current >= 5) revert` should be
changed to `if (current > 5) revert`. That suggestion contradicts a cap
of 5:

| Guard | current values allowed to rent | Max concurrent rentals |
| --- | --- | --- |
| `if (current >= 5) revert` | 0, 1, 2, 3, 4 | **5** (correct) |
| `if (current > 5) revert` | 0, 1, 2, 3, 4, 5 | **6** (one over the cap) |

With `> 5`, a renter already holding 5 tools passes the check and takes
a 6th. The intended limit is 5, so this contract keeps the max-5
semantics and writes them in the clearest form:

```solidity
require(
    currentRentals[msg.sender] < MAX_CONCURRENT_RENTALS, // 5
    "rental cap reached: max 5 concurrent"
);
```

The boundary tests pin this down: the 5th concurrent rental succeeds,
the 6th reverts, and `currentRentals` is still exactly 5 afterwards.

## Validation rules

| Input | Rule | Boundary behaviour |
| --- | --- | --- |
| Concurrent rentals per renter | `< 5` before renting | 5th ok, 6th reverts |
| `durationDays` | 1..30 inclusive | 0 and 31 revert, 1 and 30 ok |
| `depositWei` | `> 0` and `<= 1 ether` (`MAX_DEPOSIT_WEI`) | 0 and cap+1 wei revert, exactly cap ok |
| `dailyRateWei` | `> 0` | 0 reverts |
| `name` | 1..64 bytes | empty / oversized reverts |
| `msg.value` | exactly `deposit + dailyRate * durationDays` | +/- 1 wei reverts |

## Lifecycle

1. `listTool(name, depositWei, dailyRateWei)` — owner lists a tool.
2. `rentTool(toolId, durationDays)` payable — fee is credited to the
   owner, deposit is escrowed, `currentRentals[renter]` increments.
3. `returnTool(toolId)` — renter returns; deposit becomes withdrawable,
   one rental slot frees up. Late return is accepted with a full refund
   until the owner reclaims.
4. `reclaimOverdue(toolId)` — after `dueAt + 3 days`, the owner frees
   the tool, releases the renter's slot and keeps the deposit.
5. `withdraw()` — pull accumulated fees / refunds / forfeits.
6. `delistTool(toolId)` — owner unlists while the tool is not rented.

## Quick start

```bash
npm install
npm run compile   # solc compile of contract + Foundry test file
npm test          # boundary tests on a local in-memory EVM (ganache)
```

With Foundry installed, the same boundary suite also runs as:

```bash
forge test        # test/ToolShare.t.sol, no forge-std dependency
```

## Layout

```
contracts/ToolShare.sol    the contract (Solidity ^0.8.24)
test/ToolShare.t.sol       Foundry boundary tests (self-contained)
scripts/compile.mjs        solc compile check
scripts/boundary.test.mjs  ganache boundary tests mirroring the .t.sol suite
foundry.toml               Foundry config
```

## Submission checklist

- [x] Rental cap is exactly 5 concurrent, stated as
      `require(current < MAX_CONCURRENT_RENTALS)`; discrepancy with the
      steward's `> 5` suggestion documented above and in the contract.
- [x] Duration validated 1..30 inclusive; deposit validated > 0 and
      <= cap; no clamping anywhere, out-of-range reverts.
- [x] Boundary tests cover cap (5 ok / 6 revert / count unchanged),
      duration (0/1/30/31), deposit (0/cap/cap+1), exact payment,
      per-renter cap, slot freeing, overdue reclaim, withdraw-once.
- [x] Compiles clean with solc 0.8.39 (optimizer 200 runs); boundary
      suite passes 18/18 on a local EVM.
- [ ] Deploy to the target testnet and record the contract address here.
- [ ] Verify source on the block explorer.
- [ ] Add a demo link / screenshots of list → rent → return → withdraw.
- [ ] Submit (not done yet, awaiting owner approval).
