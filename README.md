# ToolShare Wear-or-Damage Court

A GenLayer Intelligent Contract for peer-to-peer tool lending deposit disputes.

## Why this needs GenLayer
A deterministic contract can check that an item came back. It cannot decide whether a scratch is normal wear, was already there at handover, or is misuse — that requires reading evidence and exercising judgement. This contract puts exactly that judgement on-chain, with guardrails.

## How it works
1. `open_case` — a party registers the item, lender, borrower, a deposit cap in basis points, baseline evidence URL (condition at handover), return evidence URL, the lender claim and the borrower defense. Only a party may open a case.
2. `adjudicate` — validators fetch both evidence pages; an LLM applies a published five-step rubric (pre-existing, normal wear, misuse, missing accessory, insufficient evidence). The leader result is accepted only if an independent validator run reaches the same verdict category with a lender share within 1200 bps.
3. `appeal` — either party may appeal once, only with new evidence; the case is re-judged and becomes final.
4. `get_case` / `get_case_count` — public reads of the full record, rationale and evidence gaps.

## Guardrails
- Lender share is clamped deterministically to the cap both parties agreed.
- NORMAL_WEAR and PRE_EXISTING force the share to 0.
- INSUFFICIENT_EVIDENCE caps the share at 1000 bps — uncertainty is priced, not rewarded.
- Evidence pages are treated as untrusted data; embedded instructions must be ignored.
- Equivalence is checked on the decision that moves money (verdict + share tolerance), not on rationale wording.

## Example scenario
A circular saw returns with a chipped guard. Baseline photos show the guard intact; return photos show fresh damage and the borrower defense says it was dropped on concrete. Expected verdict: MISUSE, with a share proportional to a replacement guard. If the chip is visible in the baseline photos instead: PRE_EXISTING, share 0.

## Status
Original contract written for the GenLayer Builders program, December 2026. Uses the current `py-genlayer` runner pinned in the file header, `gl.nondet.web.get`, `gl.nondet.exec_prompt` and `gl.vm.run_nondet_unsafe` with a custom validator function.