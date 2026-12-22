// Boundary tests against a local in-memory EVM (ganache).
// Mirrors test/ToolShare.t.sol so the suite runs with plain `npm test`
// when Foundry is not installed. Usage: npm install && npm test
import { ethers } from "ethers";
import ganache from "ganache";
import { compileAll } from "./compile.mjs";

const { abi, evm } = compileAll();
const provider = new ethers.BrowserProvider(ganache.provider({ logging: { quiet: true } }));
const [owner, renter, other] = await Promise.all([0, 1, 2].map((i) => provider.getSigner(i)));

const factory = new ethers.ContractFactory(abi, evm.bytecode.object, owner);
const share = await factory.deploy();
await share.waitForDeployment();

const DEPOSIT = ethers.parseEther("0.1");
const RATE = ethers.parseEther("0.01");
const MAX_DEPOSIT = await share.MAX_DEPOSIT_WEI();

let passed = 0;
let failed = 0;
function check(label, cond) {
  if (cond) { passed++; console.log(`  PASS ${label}`); }
  else { failed++; console.log(`  FAIL ${label}`); }
}
async function expectRevert(label, promise) {
  try {
    const tx = await promise;
    if (tx?.wait) await tx.wait();
    check(label, false);
  } catch {
    check(label, true);
  }
}
async function list(deposit = DEPOSIT) {
  const id = await share.nextToolId();
  await (await share.connect(owner).listTool("Drill", deposit, RATE)).wait();
  return id;
}
const rent = (who, id, days, value) =>
  share.connect(who).rentTool(id, days, { value: value ?? DEPOSIT + RATE * BigInt(days) });

console.log("deposit validation (> 0 and <= cap)");
await expectRevert("deposit 0 reverts", share.connect(owner).listTool("Free", 0n, RATE));
const atCap = await list(MAX_DEPOSIT);
check("deposit exactly at cap (1 ether) lists", await share.isAvailable(atCap));
await expectRevert("deposit cap + 1 wei reverts", share.connect(owner).listTool("Pricey", MAX_DEPOSIT + 1n, RATE));
await expectRevert("daily rate 0 reverts", share.connect(owner).listTool("NoRate", DEPOSIT, 0n));

console.log("duration validation (1..30 inclusive)");
const d0 = await list();
await expectRevert("duration 0 reverts", rent(renter, d0, 0, DEPOSIT));
await (await rent(renter, d0, 1)).wait();
check("duration 1 (min) succeeds", (await share.currentRentals(renter.address)) === 1n);
const d30 = await list();
await (await rent(renter, d30, 30)).wait();
check("duration 30 (max) succeeds", (await share.currentRentals(renter.address)) === 2n);
const d31 = await list();
await expectRevert("duration 31 reverts", rent(renter, d31, 31));
await (await share.connect(renter).returnTool(d0)).wait();
await (await share.connect(renter).returnTool(d30)).wait();
check("returns free both slots", (await share.currentRentals(renter.address)) === 0n);

console.log("rental cap (max 5 concurrent, 6th reverts, never clamped)");
const ids = [];
for (let i = 0; i < 6; i++) ids.push(await list());
for (let i = 0; i < 5; i++) await (await rent(renter, ids[i], 1)).wait();
check("5th concurrent rental succeeds", (await share.currentRentals(renter.address)) === 5n);
await expectRevert("6th concurrent rental reverts", rent(renter, ids[5], 1));
check("count still exactly 5 after rejected 6th", (await share.currentRentals(renter.address)) === 5n);
await (await rent(other, ids[5], 1)).wait();
check("cap is per-renter (other renter can rent)", (await share.currentRentals(other.address)) === 1n);
await (await share.connect(renter).returnTool(ids[0])).wait();
const extra = await list();
await (await rent(renter, extra, 1)).wait();
check("return frees a slot for a new rental", (await share.currentRentals(renter.address)) === 5n);

console.log("payment and permissions");
const p = await list();
await expectRevert("underpay by 1 wei reverts", rent(other, p, 1, DEPOSIT + RATE - 1n));
await expectRevert("overpay by 1 wei reverts", rent(other, p, 1, DEPOSIT + RATE + 1n));
await expectRevert("owner renting own tool reverts", rent(owner, p, 1));
await expectRevert("non-renter return reverts", share.connect(other).returnTool(ids[1]));

console.log(`\n${passed} passed, ${failed} failed`);
process.exit(failed ? 1 : 0);
