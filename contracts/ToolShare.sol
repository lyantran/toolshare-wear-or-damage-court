// SPDX-License-Identifier: MIT
pragma solidity ^0.8.24;

/// @title ToolShare
/// @notice Peer-to-peer tool rental with escrowed deposits.
///         A renter may hold at most MAX_CONCURRENT_RENTALS (5) active
///         rentals at the same time. The cap is enforced by rejecting
///         out-of-range requests outright; values are never clamped or
///         rewritten to fit.
///
/// @dev Cap semantics (see README "Cap discrepancy note"):
///      The steward report claimed `if (current >= 5) revert` should be
///      `if (current > 5) revert`. That change would be wrong for a cap
///      of 5: `>= 5` lets current = 0..4 proceed, so the 5th rental is
///      the last allowed (max 5 concurrent). `> 5` would also let
///      current = 5 proceed, allowing a 6th rental (max 6 concurrent),
///      contradicting the stated cap. This contract therefore keeps the
///      max-5 semantics and states them in the clearest form:
///      `require(currentRentals[renter] < MAX_CONCURRENT_RENTALS)`.
contract ToolShare {
    /// @notice Maximum active rentals one renter may hold at once.
    uint256 public constant MAX_CONCURRENT_RENTALS = 5;
    /// @notice Shortest allowed rental length, in days (inclusive).
    uint256 public constant MIN_DURATION_DAYS = 1;
    /// @notice Longest allowed rental length, in days (inclusive).
    uint256 public constant MAX_DURATION_DAYS = 30;
    /// @notice Upper bound for a tool's required deposit.
    uint256 public constant MAX_DEPOSIT_WEI = 1 ether;
    /// @notice Grace period after the due date before the owner may
    ///         reclaim the tool and keep the deposit.
    uint256 public constant OVERDUE_GRACE = 3 days;

    struct Tool {
        address owner;
        string name;
        uint256 depositWei;
        uint256 dailyRateWei;
        bool listed;
    }

    struct Rental {
        address renter;
        uint64 startAt;
        uint64 dueAt;
        uint256 depositWei;
        bool active;
    }

    uint256 public nextToolId;
    mapping(uint256 => Tool) public tools;
    mapping(uint256 => Rental) public rentals;
    /// @notice Active rental count per renter; the value the cap checks.
    mapping(address => uint256) public currentRentals;
    /// @notice Pull-payment balances (rental fees, refunds, forfeits).
    mapping(address => uint256) public pendingWithdrawals;

    bool private _entered;

    event ToolListed(
        uint256 indexed toolId,
        address indexed owner,
        string name,
        uint256 depositWei,
        uint256 dailyRateWei
    );
    event ToolDelisted(uint256 indexed toolId, address indexed owner);
    event ToolRented(
        uint256 indexed toolId,
        address indexed renter,
        uint256 durationDays,
        uint256 depositWei,
        uint256 feeWei,
        uint64 dueAt
    );
    event ToolReturned(uint256 indexed toolId, address indexed renter, uint256 depositRefundedWei);
    event ToolReclaimed(uint256 indexed toolId, address indexed owner, address indexed renter, uint256 depositForfeitedWei);
    event Withdrawn(address indexed account, uint256 amountWei);

    modifier nonReentrant() {
        require(!_entered, "reentrant call");
        _entered = true;
        _;
        _entered = false;
    }

    /// @notice List a tool for rent.
    /// @param name Display name, 1..64 bytes.
    /// @param depositWei Refundable deposit; must be > 0 and <= MAX_DEPOSIT_WEI.
    /// @param dailyRateWei Rental fee per day; must be > 0.
    /// @return toolId Id of the newly listed tool.
    function listTool(string calldata name, uint256 depositWei, uint256 dailyRateWei)
        external
        returns (uint256 toolId)
    {
        uint256 nameLength = bytes(name).length;
        require(nameLength >= 1 && nameLength <= 64, "name length 1..64");
        require(depositWei > 0, "deposit must be > 0");
        require(depositWei <= MAX_DEPOSIT_WEI, "deposit above cap");
        require(dailyRateWei > 0, "daily rate must be > 0");

        toolId = nextToolId++;
        tools[toolId] = Tool({
            owner: msg.sender,
            name: name,
            depositWei: depositWei,
            dailyRateWei: dailyRateWei,
            listed: true
        });
        emit ToolListed(toolId, msg.sender, name, depositWei, dailyRateWei);
    }

    /// @notice Remove a tool from listing. Only while it is not rented out.
    function delistTool(uint256 toolId) external {
        Tool storage tool = tools[toolId];
        require(tool.listed, "tool not listed");
        require(msg.sender == tool.owner, "only owner");
        require(!rentals[toolId].active, "tool is rented");
        tool.listed = false;
        emit ToolDelisted(toolId, msg.sender);
    }

    /// @notice Rent a tool. Payment must equal deposit + dailyRate * durationDays.
    /// @param toolId Tool to rent.
    /// @param durationDays Rental length; must be within 1..30 days inclusive.
    /// @dev Reverts when the renter already holds MAX_CONCURRENT_RENTALS
    ///      active rentals, i.e. the 6th concurrent rental is rejected and
    ///      the count is left unchanged (never clamped).
    function rentTool(uint256 toolId, uint256 durationDays) external payable {
        Tool storage tool = tools[toolId];
        require(tool.listed, "tool not listed");
        require(!rentals[toolId].active, "tool unavailable");
        require(msg.sender != tool.owner, "owner cannot rent own tool");
        require(
            durationDays >= MIN_DURATION_DAYS && durationDays <= MAX_DURATION_DAYS,
            "duration must be 1..30 days"
        );
        require(
            currentRentals[msg.sender] < MAX_CONCURRENT_RENTALS,
            "rental cap reached: max 5 concurrent"
        );

        uint256 feeWei = tool.dailyRateWei * durationDays;
        require(msg.value == tool.depositWei + feeWei, "pay deposit + fee exactly");

        currentRentals[msg.sender] += 1;
        uint64 dueAt = uint64(block.timestamp + durationDays * 1 days);
        rentals[toolId] = Rental({
            renter: msg.sender,
            startAt: uint64(block.timestamp),
            dueAt: dueAt,
            depositWei: tool.depositWei,
            active: true
        });
        pendingWithdrawals[tool.owner] += feeWei;

        emit ToolRented(toolId, msg.sender, durationDays, tool.depositWei, feeWei, dueAt);
    }

    /// @notice Return a rented tool; the deposit becomes withdrawable by
    ///         the renter and one rental slot frees up. Returning late is
    ///         still accepted (full refund) until the owner reclaims.
    function returnTool(uint256 toolId) external {
        Rental storage rental = rentals[toolId];
        require(rental.active, "no active rental");
        require(msg.sender == rental.renter, "only renter");

        uint256 depositWei = rental.depositWei;
        rental.active = false;
        currentRentals[msg.sender] -= 1;
        pendingWithdrawals[msg.sender] += depositWei;

        emit ToolReturned(toolId, msg.sender, depositWei);
    }

    /// @notice Owner reclaim after due date + OVERDUE_GRACE: the tool is
    ///         freed, the renter's slot is released, and the deposit is
    ///         forfeited to the owner.
    function reclaimOverdue(uint256 toolId) external {
        Tool storage tool = tools[toolId];
        Rental storage rental = rentals[toolId];
        require(rental.active, "no active rental");
        require(msg.sender == tool.owner, "only owner");
        require(block.timestamp > uint256(rental.dueAt) + OVERDUE_GRACE, "not yet reclaimable");

        address renter = rental.renter;
        uint256 depositWei = rental.depositWei;
        rental.active = false;
        currentRentals[renter] -= 1;
        pendingWithdrawals[msg.sender] += depositWei;

        emit ToolReclaimed(toolId, msg.sender, renter, depositWei);
    }

    /// @notice Withdraw accumulated fees / refunds / forfeited deposits.
    function withdraw() external nonReentrant {
        uint256 amountWei = pendingWithdrawals[msg.sender];
        require(amountWei > 0, "nothing to withdraw");
        pendingWithdrawals[msg.sender] = 0;
        (bool ok, ) = msg.sender.call{value: amountWei}("");
        require(ok, "withdraw failed");
        emit Withdrawn(msg.sender, amountWei);
    }

    /// @notice Whether a tool can be rented right now.
    function isAvailable(uint256 toolId) external view returns (bool) {
        return tools[toolId].listed && !rentals[toolId].active;
    }
}
