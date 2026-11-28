// SPDX-License-Identifier: UNLICENSED
pragma solidity ^0.8.20;

import "forge-std/Test.sol";

/// @notice PoC for Mantis / Inverse Finance (FiRM) hypothesis H4:
///  A user who fully repays their debt (DBR.debts == 0, lastUpdated > 0)
///  can never borrow again on markets whose BorrowController is NOT a
///  DBR minter, because BorrowController.borrowAllowed() returns false
///  in the edge-case branch and there is no self-service recovery.
///  Live state at fork block 26514979 (28 Nov 2026):
///   - BorrowController 0xeebe... (sFRAX, crvUSD-DOLA-Convex,
///     crvUSD-DOLA-Yearn): DBR.minters() == false  -> OPEN
///   - BorrowController 0x01ec... (CRV, stETH, yvyCRV):
///     DBR.minters() == true                       -> mitigated
///  Fork-only test. No mainnet transactions, no real funds, no keys.
///  Two fork-only setup steps are disclosed in POC.md: the three
///  0xeebe markets are borrowPaused live, so the sFRAX market is
///  unpaused via a gov prank, and it is funded with DOLA via deal
///  (live DOLA balance is 0). Both are operational state, not part
///  of the vulnerability mechanism.
///
///  Fork artifact, handled explicitly: Chainlink feeds are frozen at
///  the fork block, so a long loan makes the price look stale.
///  The PRIMARY proof therefore uses a short loan (30 min + 1 min),
///  sized from the feeds' measured freshness at the fork block
///  (sFRAX feed age 648s, threshold 3660s; CRV feed age 12368s,
///  threshold 86460s), and asserts isPriceStale() == false right
///  before the second borrow, so the ONLY difference between the
///  two markets is the minter status. The 30-day variant is kept
///  as a realistic-journey test for the victim only, with the
///  staleness confound measured and disclosed; attribution there
///  rests on source order (the edge-case block in
///  BorrowController.borrowAllowed runs BEFORE the staleness
///  check), plus the short-gap proof where staleness is absent.

interface IERC20 {
    function approve(address spender, uint256 amount) external returns (bool);
    function balanceOf(address account) external view returns (uint256);
}

interface IMarket {
    function deposit(uint256 amount) external;
    function borrow(uint256 amount) external;
    function repay(address user, uint256 amount) external;
    function withdraw(uint256 amount) external;
    function debts(address user) external view returns (uint256);
    function borrowPaused() external view returns (bool);
    function pauseBorrows(bool _value) external;
    function collateralFactorBps() external view returns (uint256);
    function getCreditLimit(address user) external view returns (uint256);
}

interface IDBR {
    function debts(address user) external view returns (uint256);
    function lastUpdated(address user) external view returns (uint256);
    function dueTokensAccrued(address user) external view returns (uint256);
    function balanceOf(address user) external view returns (uint256);
    function deficitOf(address user) external view returns (uint256);
    function minters(address who) external view returns (bool);
    function accrueDueTokens(address user) external;
}

interface IBorrowController {
    function borrowAllowed(address msgSender, address borrower, uint256 amount) external returns (bool);
    function minDebts(address market) external view returns (uint256);
    function dailyLimits(address market) external view returns (uint256);
    function dailyBorrows(address market, uint256 day) external view returns (uint256);
    function isPriceStale(address market) external view returns (bool);
}

contract H4PoC is Test {
    uint256 constant FORK_BLOCK = 26514979;
    uint256 constant BORROW_AMOUNT = 5000 ether; // DOLA, above minDebt 3000
    uint256 constant COLLATERAL_AMOUNT = 100_000 ether;

    address constant DOLA = 0x865377367054516e17014CcdED1e7d814EDC9ce4;
    address constant DBR = 0xAD038Eb671c44b853887A7E32528FaB35dC5D710;
    address constant SFRAX = 0xA663B02CF0a4b149d2aD41910CB81e23e1c41c32;
    address constant CRV = 0xD533a949740bb3306d119CC777fa900bA034cd52;
    address constant SFRAX_MKT = 0xFEA3A862eE4b3F9b6015581d6d2D25AF816C54f1;
    address constant CRV_MKT = 0x63fAd99705a255fE2D500e498dbb3A9aE5AA1Ee8;
    address constant BC_OPEN = 0xEEBea1ed06EeB120CbF72Fad195683746b5A5245;
    address constant BC_SAFE = 0x01ECA33e20a4c379Bd8A5361f896A7dd2bAE4ce8;
    address constant GOV = 0x926dF14a23BE491164dCF93f4c468A50ef659D5B;

    address user = address(0xBEEF);
    address user2 = address(0xBEEF2);

    function setUp() public {
        vm.createSelectFork("mainnet", FORK_BLOCK);
        emit log_named_uint("fork block", block.number);
        emit log_named_uint("fork timestamp", block.timestamp);
        vm.label(user, "victim");
        vm.label(user2, "control");
        vm.label(SFRAX_MKT, "sFRAX market");
        vm.label(CRV_MKT, "CRV market");
        vm.label(BC_OPEN, "BC 0xeebe (non-minter)");
        vm.label(BC_SAFE, "BC 0x01ec (minter)");
    }

    // ---- live config facts at the fork block (no mutation) ----

    function test_H4_liveConfig() public view {
        IDBR dbr = IDBR(DBR);
        assertFalse(dbr.minters(BC_OPEN), "0xeebe must NOT be a minter");
        assertTrue(dbr.minters(BC_SAFE), "0x01ec must be a minter");
        assertTrue(IMarket(SFRAX_MKT).borrowPaused(), "sFRAX market paused live");
        assertFalse(IMarket(CRV_MKT).borrowPaused(), "CRV market unpaused live");
        assertEq(IMarket(SFRAX_MKT).collateralFactorBps(), 9000);
        assertEq(IMarket(CRV_MKT).collateralFactorBps(), 6300);
        assertEq(IBorrowController(BC_OPEN).minDebts(SFRAX_MKT), 3000 ether);
        assertEq(IBorrowController(BC_SAFE).minDebts(CRV_MKT), 3000 ether);
        assertFalse(IBorrowController(BC_OPEN).isPriceStale(SFRAX_MKT));
        assertFalse(IBorrowController(BC_SAFE).isPriceStale(CRV_MKT));
        assertEq(IERC20(DOLA).balanceOf(SFRAX_MKT), 0, "sFRAX market holds 0 DOLA live");
        assertGe(IERC20(DOLA).balanceOf(CRV_MKT), 500_000 ether);
    }

    // ---- main scenario (PRIMARY PROOF, short gap, staleness excluded) ----
    // sFRAX victim: borrow -> repay in full -> second borrow blocked.

    function test_H4_sfraxVictimBlockedForever() public {
        IDBR dbr = IDBR(DBR);
        IMarket sMarket = IMarket(SFRAX_MKT);
        IBorrowController bcOpen = IBorrowController(BC_OPEN);

        // Fork-only setup (disclosed in POC.md): unpause + fund the market.
        // Live state is paused with 0 DOLA; both are operational state.
        deal(DOLA, SFRAX_MKT, 500_000 ether);
        vm.prank(GOV);
        sMarket.pauseBorrows(false);
        assertFalse(sMarket.borrowPaused(), "fork setup: market unpaused");

        // Fund the victim: collateral + DBR buffer for the deficit check.
        deal(SFRAX, user, COLLATERAL_AMOUNT);
        deal(DBR, user, 10_000 ether);
        deal(DOLA, user, 0);

        // Step 1: first borrow (fresh user, lastUpdated == 0, no edge case).
        vm.startPrank(user, user);
        IERC20(SFRAX).approve(SFRAX_MKT, COLLATERAL_AMOUNT);
        sMarket.deposit(COLLATERAL_AMOUNT);
        assertGe(sMarket.getCreditLimit(user), BORROW_AMOUNT, "credit must cover borrow");
        sMarket.borrow(BORROW_AMOUNT);
        vm.stopPrank();
        assertEq(sMarket.debts(user), BORROW_AMOUNT);
        assertEq(dbr.debts(user), BORROW_AMOUNT);
        assertEq(IERC20(DOLA).balanceOf(user), BORROW_AMOUNT);
        emit log_string("step1: first borrow OK");

        // Step 2: 30 minutes pass, then repay in full.
        vm.warp(block.timestamp + 30 minutes);
        assertGt(dbr.lastUpdated(user), 0);
        vm.startPrank(user, user);
        IERC20(DOLA).approve(SFRAX_MKT, BORROW_AMOUNT);
        sMarket.repay(user, type(uint256).max);
        vm.stopPrank();
        assertEq(sMarket.debts(user), 0, "market debt must be 0 after full repay");
        assertEq(dbr.debts(user), 0, "DBR debt must be 0 after full repay");
        uint256 lastUpdatedAfterRepay = dbr.lastUpdated(user);
        assertGt(lastUpdatedAfterRepay, 0);
        assertGt(dbr.dueTokensAccrued(user), 0, "DBR due tokens must have accrued");
        emit log_named_uint("step2: dueTokensAccrued after full repay (DBR)", dbr.dueTokensAccrued(user));
        emit log_named_uint("step2: lastUpdated after repay", lastUpdatedAfterRepay);

        // Step 3: one more minute, so lastUpdated != block.timestamp.
        vm.warp(block.timestamp + 1 minutes);

        // Step 4: self-recovery attempts must be no-ops.
        dbr.accrueDueTokens(user);
        assertEq(dbr.lastUpdated(user), lastUpdatedAfterRepay, "accrueDueTokens must NOT reset lastUpdated");
        vm.prank(user, user);
        sMarket.repay(user, 0);
        assertEq(dbr.lastUpdated(user), lastUpdatedAfterRepay, "repay(0) must NOT reset lastUpdated");
        assertEq(dbr.debts(user), 0);
        emit log_string("step4: no self-service recovery (accrueDueTokens + repay(0) are no-ops)");

        // Step 5: the operative check, called exactly as the market calls it.
        // Staleness is PROVABLY absent here, so the false can only come
        // from the edge-case block (which precedes the staleness check).
        assertFalse(bcOpen.isPriceStale(SFRAX_MKT), "price must be fresh at second borrow");
        assertGt(dbr.lastUpdated(user), 0, "edge-case precondition: lastUpdated > 0");
        assertEq(dbr.debts(user), 0, "edge-case precondition: debts == 0");
        assertTrue(dbr.lastUpdated(user) != block.timestamp, "edge-case precondition: lastUpdated != now");
        vm.prank(SFRAX_MKT, user);
        bool allowed = bcOpen.borrowAllowed(user, user, BORROW_AMOUNT);
        assertFalse(allowed, "borrowAllowed must return false for the edge-case user");
        emit log_string("step5: borrowAllowed(user) on BC 0xeebe returns false (price fresh, edge case is the cause)");

        // Step 6: the second borrow reverts with the exact protocol message.
        vm.prank(user, user);
        vm.expectRevert("Denied by borrow controller");
        sMarket.borrow(BORROW_AMOUNT);
        emit log_string("step6: second borrow reverts 'Denied by borrow controller'");

        // Step 7: the block persists (not a one-block quirk).
        vm.warp(block.timestamp + 365 days);
        vm.prank(SFRAX_MKT, user);
        assertFalse(bcOpen.borrowAllowed(user, user, BORROW_AMOUNT), "still blocked 1 year later");
        emit log_string("step7: still blocked after +365 days (permanent while BC is not a minter)");

        // Step 8: funds are NOT locked — collateral can still be withdrawn.
        // Only future borrowing is denied.
        vm.prank(user, user);
        sMarket.withdraw(COLLATERAL_AMOUNT);
        assertEq(IERC20(SFRAX).balanceOf(user), COLLATERAL_AMOUNT);
        emit log_string("step8: victim can still withdraw all collateral (funds not locked)");
    }

    // ---- control (PRIMARY PROOF, same short gap): CRV market, minter BC ----

    function test_H4_crvControlBorrowsAgain() public {
        IDBR dbr = IDBR(DBR);
        IMarket cMarket = IMarket(CRV_MKT);
        IBorrowController bcSafe = IBorrowController(BC_SAFE);

        deal(CRV, user2, COLLATERAL_AMOUNT);
        deal(DBR, user2, 10_000 ether);

        // Step 1: first borrow on the control market.
        vm.startPrank(user2, user2);
        IERC20(CRV).approve(CRV_MKT, COLLATERAL_AMOUNT);
        cMarket.deposit(COLLATERAL_AMOUNT);
        assertGe(cMarket.getCreditLimit(user2), BORROW_AMOUNT, "credit must cover borrow");
        cMarket.borrow(BORROW_AMOUNT);
        vm.stopPrank();
        assertEq(cMarket.debts(user2), BORROW_AMOUNT);
        emit log_string("control step1: first borrow OK");

        // Step 2: 30 minutes pass, then repay in full.
        vm.warp(block.timestamp + 30 minutes);
        vm.startPrank(user2, user2);
        IERC20(DOLA).approve(CRV_MKT, BORROW_AMOUNT);
        cMarket.repay(user2, type(uint256).max);
        vm.stopPrank();
        assertEq(cMarket.debts(user2), 0);
        assertEq(dbr.debts(user2), 0);
        assertGt(dbr.lastUpdated(user2), 0);

        // Step 3: one more minute.
        vm.warp(block.timestamp + 1 minutes);

        // Step 4: the operative check returns TRUE and mints compensation.
        // Price is provably fresh, so the only difference vs the victim
        // test is the BorrowController's minter status.
        assertFalse(bcSafe.isPriceStale(CRV_MKT), "price must be fresh at second borrow");
        uint256 dbrBefore = dbr.balanceOf(user2);
        vm.prank(CRV_MKT, user2);
        bool allowed = bcSafe.borrowAllowed(user2, user2, BORROW_AMOUNT);
        assertTrue(allowed, "borrowAllowed must return true on the minter BC");
        uint256 minted = dbr.balanceOf(user2) - dbrBefore;
        assertGt(minted, 0, "BC must mint the edge-case deficit as compensation");
        emit log_named_uint("control step4: DBR minted as edge-case compensation", minted);

        // Step 5: the second borrow succeeds.
        vm.prank(user2, user2);
        cMarket.borrow(BORROW_AMOUNT);
        assertEq(cMarket.debts(user2), BORROW_AMOUNT);
        assertEq(dbr.debts(user2), BORROW_AMOUNT);
        emit log_string("control step5: second borrow SUCCEEDS on the minter-BC market");
    }

    // ---- realistic-journey variant (victim only, 30-day loan) ----
    // After a 30-day warp the frozen fork oracle IS stale; this is a
    // fork artifact (live, Chainlink keeps updating). The revert is
    // still attributable to the edge case because the edge-case block
    // runs BEFORE the staleness check in BorrowController.borrowAllowed,
    // and the short-gap test above proves the same revert with a
    // provably fresh price.

    function test_H4_longLoanVictimStillBlocked() public {
        IDBR dbr = IDBR(DBR);
        IMarket sMarket = IMarket(SFRAX_MKT);
        IBorrowController bcOpen = IBorrowController(BC_OPEN);

        deal(DOLA, SFRAX_MKT, 500_000 ether);
        vm.prank(GOV);
        sMarket.pauseBorrows(false);

        deal(SFRAX, user, COLLATERAL_AMOUNT);
        deal(DBR, user, 10_000 ether);

        vm.startPrank(user, user);
        IERC20(SFRAX).approve(SFRAX_MKT, COLLATERAL_AMOUNT);
        sMarket.deposit(COLLATERAL_AMOUNT);
        sMarket.borrow(BORROW_AMOUNT);
        vm.stopPrank();
        assertEq(sMarket.debts(user), BORROW_AMOUNT);

        vm.warp(block.timestamp + 30 days);
        vm.startPrank(user, user);
        IERC20(DOLA).approve(SFRAX_MKT, BORROW_AMOUNT);
        sMarket.repay(user, type(uint256).max);
        vm.stopPrank();
        assertEq(sMarket.debts(user), 0);
        assertEq(dbr.debts(user), 0);
        uint256 dueAccrued = dbr.dueTokensAccrued(user);
        assertGt(dueAccrued, 0);
        emit log_named_uint("long: dueTokensAccrued after 30d full repay (DBR)", dueAccrued);

        vm.warp(block.timestamp + 1 days);

        // Measure + disclose the fork artifact.
        bool stale = bcOpen.isPriceStale(SFRAX_MKT);
        emit log_named_string("long: isPriceStale after +31d warp (fork artifact, feed frozen)", stale ? "true" : "false");
        assertTrue(stale, "expected: frozen fork oracle is stale after 31 days");
        // Edge-case preconditions hold; the edge-case block precedes
        // the staleness check in source order, so it decides first.
        assertGt(dbr.lastUpdated(user), 0);
        assertEq(dbr.debts(user), 0);
        assertTrue(dbr.lastUpdated(user) != block.timestamp);

        vm.prank(user, user);
        vm.expectRevert("Denied by borrow controller");
        sMarket.borrow(BORROW_AMOUNT);
        emit log_string("long: second borrow after a 30-day loan reverts 'Denied by borrow controller'");
    }
}
