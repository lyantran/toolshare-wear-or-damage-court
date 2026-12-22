// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

import {ToolShare} from "../contracts/ToolShare.sol";

/// @dev Minimal cheatcode surface so the suite runs under `forge test`
///      without a forge-std dependency.
interface Vm {
    function prank(address sender) external;
    function deal(address account, uint256 newBalance) external;
    function warp(uint256 newTimestamp) external;
    function expectRevert() external;
}

/// @notice Boundary tests for the rental cap and input validation.
///         The cap is max 5 concurrent rentals: the 5th succeeds, the
///         6th reverts, and the count is never clamped or rewritten.
contract ToolShareTest {
    Vm internal constant vm = Vm(0x7109709ECfa91a80626fF3989D68f67F5b1DD12D);

    ToolShare internal share;
    address internal owner = address(0xA11CE);
    address internal renter = address(0xB0B);
    address internal other = address(0xCAFE);

    uint256 internal constant DEPOSIT = 0.1 ether;
    uint256 internal constant RATE = 0.01 ether;

    function setUp() public {
        share = new ToolShare();
        vm.deal(owner, 100 ether);
        vm.deal(renter, 100 ether);
        vm.deal(other, 100 ether);
    }

    // ---------- helpers ----------

    function _list(uint256 depositWei) internal returns (uint256 toolId) {
        vm.prank(owner);
        toolId = share.listTool("Drill", depositWei, RATE);
    }

    function _rent(uint256 toolId, uint256 durationDays) internal {
        (, , uint256 depositWei, uint256 rateWei, ) = share.tools(toolId);
        vm.prank(renter);
        share.rentTool{value: depositWei + rateWei * durationDays}(toolId, durationDays);
    }

    function _assertEq(uint256 actual, uint256 expected, string memory label) internal pure {
        require(actual == expected, label);
    }

    // ---------- cap: max 5 concurrent ----------

    function testFifthRentalSucceedsSixthReverts() public {
        uint256[] memory ids = new uint256[](6);
        for (uint256 i = 0; i < 6; i++) ids[i] = _list(DEPOSIT);

        for (uint256 i = 0; i < 5; i++) _rent(ids[i], 1);
        _assertEq(share.currentRentals(renter), 5, "5 active after 5 rents");

        // 6th concurrent rental must revert; count stays exactly 5.
        vm.prank(renter);
        vm.expectRevert();
        share.rentTool{value: DEPOSIT + RATE}(ids[5], 1);
        _assertEq(share.currentRentals(renter), 5, "count unchanged after rejected 6th");
    }

    function testReturnFreesSlot() public {
        uint256[] memory ids = new uint256[](6);
        for (uint256 i = 0; i < 6; i++) ids[i] = _list(DEPOSIT);
        for (uint256 i = 0; i < 5; i++) _rent(ids[i], 1);

        vm.prank(renter);
        share.returnTool(ids[0]);
        _assertEq(share.currentRentals(renter), 4, "4 active after return");
        _assertEq(share.pendingWithdrawals(renter), DEPOSIT, "deposit refund queued");

        _rent(ids[5], 1);
        _assertEq(share.currentRentals(renter), 5, "back to 5 after renting freed slot");
    }

    function testCapIsPerRenter() public {
        uint256[] memory ids = new uint256[](6);
        for (uint256 i = 0; i < 6; i++) ids[i] = _list(DEPOSIT);
        for (uint256 i = 0; i < 5; i++) _rent(ids[i], 1);

        vm.prank(other);
        share.rentTool{value: DEPOSIT + RATE}(ids[5], 1);
        _assertEq(share.currentRentals(other), 1, "other renter unaffected by cap");
    }

    // ---------- duration: 1..30 inclusive ----------

    function testDurationBoundaries() public {
        uint256 a = _list(DEPOSIT);
        uint256 b = _list(DEPOSIT);

        vm.prank(renter);
        vm.expectRevert();
        share.rentTool{value: DEPOSIT}(a, 0); // below min

        _rent(a, 1); // min inclusive

        _rent(b, 30); // max inclusive

        uint256 c = _list(DEPOSIT);
        vm.prank(renter);
        vm.expectRevert();
        share.rentTool{value: DEPOSIT + RATE * 31}(c, 31); // above max
    }

    // ---------- deposit: > 0 and <= cap ----------

    function testDepositBoundaries() public {
        vm.prank(owner);
        vm.expectRevert();
        share.listTool("Free", 0, RATE); // zero deposit rejected

        uint256 atCap = _list(share.MAX_DEPOSIT_WEI()); // exactly at cap: ok
        require(share.isAvailable(atCap), "at-cap tool listed");

        vm.prank(owner);
        vm.expectRevert();
        share.listTool("Pricey", share.MAX_DEPOSIT_WEI() + 1, RATE); // 1 wei over cap
    }

    // ---------- payment & permissions ----------

    function testExactPaymentRequired() public {
        uint256 id = _list(DEPOSIT);
        vm.prank(renter);
        vm.expectRevert();
        share.rentTool{value: DEPOSIT + RATE - 1}(id, 1); // 1 wei short
        vm.prank(renter);
        vm.expectRevert();
        share.rentTool{value: DEPOSIT + RATE + 1}(id, 1); // 1 wei over
    }

    function testOwnerCannotRentOwnTool() public {
        uint256 id = _list(DEPOSIT);
        vm.prank(owner);
        vm.expectRevert();
        share.rentTool{value: DEPOSIT + RATE}(id, 1);
    }

    function testOnlyRenterCanReturn() public {
        uint256 id = _list(DEPOSIT);
        _rent(id, 1);
        vm.prank(other);
        vm.expectRevert();
        share.returnTool(id);
    }

    function testOverdueReclaim() public {
        uint256 id = _list(DEPOSIT);
        _rent(id, 1);

        // Too early: still inside due + grace.
        vm.prank(owner);
        vm.expectRevert();
        share.reclaimOverdue(id);

        vm.warp(block.timestamp + 1 days + share.OVERDUE_GRACE() + 1);
        vm.prank(owner);
        share.reclaimOverdue(id);

        _assertEq(share.currentRentals(renter), 0, "slot released on reclaim");
        _assertEq(
            share.pendingWithdrawals(owner),
            RATE + DEPOSIT,
            "owner gets fee + forfeited deposit"
        );
        require(share.isAvailable(id), "tool rentable again after reclaim");
    }

    function testWithdrawPaysOutOnce() public {
        uint256 id = _list(DEPOSIT);
        _rent(id, 2);
        vm.prank(renter);
        share.returnTool(id);

        uint256 before = renter.balance;
        vm.prank(renter);
        share.withdraw();
        _assertEq(renter.balance, before + DEPOSIT, "refund withdrawn");

        vm.prank(renter);
        vm.expectRevert();
        share.withdraw(); // nothing left
    }
}
