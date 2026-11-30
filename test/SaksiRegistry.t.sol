// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {Test, Vm} from "forge-std/Test.sol";
import {stdStorage, StdStorage} from "forge-std/StdStorage.sol";
import {IAccessControl} from "@openzeppelin/contracts/access/IAccessControl.sol";
import {Pausable} from "@openzeppelin/contracts/utils/Pausable.sol";
import {SaksiRegistry} from "../src/SaksiRegistry.sol";

/// @notice Uji unit dan fuzz untuk SaksiRegistry.
contract SaksiRegistryTest is Test {
    using stdStorage for StdStorage;

    SaksiRegistry internal reg;
    StdStorage private _slots;

    address internal admin = makeAddr("admin");
    address internal investigator = makeAddr("investigator");
    /// Gudang Bukti (CUSTODIAN_ROLE).
    address internal custodianA = makeAddr("custodianA");
    /// Lab Forensik (FORENSIC_ROLE).
    address internal custodianB = makeAddr("custodianB");
    address internal prosecutor = makeAddr("prosecutor");
    address internal court = makeAddr("court");
    address internal outsider = makeAddr("outsider");
    /// Personel yang tidak ditugaskan pada CASE_REF.
    address internal investigator2 = makeAddr("investigator2");
    address internal otherCustodian = makeAddr("otherCustodian");

    // immutable, not constant: sha256 is a precompile call and would consume vm.prank
    bytes32 internal immutable FILE_HASH = sha256("isi berkas bukti asli");
    bytes32 internal immutable TAMPERED_HASH = sha256("isi berkas bukti yang diubah");
    // Frontend menormalisasi nomor perkara (trim + huruf besar) lalu menghitung keccak256.
    bytes32 internal constant CASE_REF = keccak256("LP/123/XI/2026");
    bytes32 internal constant META_HASH = keccak256("Citra disk laptop tersangka");
    bytes32 internal constant NEW_CASE = keccak256("LP/777/XI/2026");

    function setUp() public {
        reg = new SaksiRegistry(admin);
        vm.startPrank(admin);
        reg.grantRole(reg.INVESTIGATOR_ROLE(), investigator);
        reg.grantRole(reg.CUSTODIAN_ROLE(), custodianA);
        reg.grantRole(reg.FORENSIC_ROLE(), custodianB);
        reg.grantRole(reg.PROSECUTOR_ROLE(), prosecutor);
        reg.grantRole(reg.COURT_ROLE(), court);
        reg.grantRole(reg.INVESTIGATOR_ROLE(), investigator2);
        reg.grantRole(reg.CUSTODIAN_ROLE(), otherCustodian);
        // Semua pihak perkara CASE_REF sudah ditugaskan; investigator2 dan otherCustodian tidak.
        reg.assignToCase(CASE_REF, investigator);
        reg.assignToCase(CASE_REF, custodianA);
        reg.assignToCase(CASE_REF, custodianB);
        reg.assignToCase(CASE_REF, prosecutor);
        reg.assignToCase(CASE_REF, court);
        vm.stopPrank();
    }

    // --- helpers ---------------------------------------------------------

    function _register() internal returns (uint256 id) {
        vm.prank(investigator);
        id = reg.registerEvidence(CASE_REF, META_HASH, FILE_HASH);
    }

    function _registerAndInitiate() internal returns (uint256 id) {
        id = _register();
        vm.prank(investigator);
        reg.initiateTransfer(id, custodianA, "Kirim ke gudang bukti");
    }

    /// Serah-terima lengkap dari `from` ke `to` dengan berkas asli.
    function _handOver(uint256 id, address from, address to) internal {
        vm.prank(from);
        reg.initiateTransfer(id, to, "");
        vm.prank(to);
        assertTrue(reg.acceptTransfer(id, FILE_HASH));
    }

    /// Bukti terdaftar lalu diserahkan ke Jaksa (Penyidik -> Jaksa).
    function _registerToProsecutor() internal returns (uint256 id) {
        id = _register();
        _handOver(id, investigator, prosecutor);
    }

    function _custody(address account) internal view returns (uint256) {
        return reg.activeCustodyCount(CASE_REF, account);
    }

    function _status(uint256 id) internal view returns (SaksiRegistry.Status) {
        return reg.getEvidence(id).status;
    }

    // --- constructor & admin ----------------------------------------------

    function test_Constructor_GrantsAdminOnly() public view {
        assertTrue(reg.hasRole(reg.DEFAULT_ADMIN_ROLE(), admin));
        assertFalse(reg.isPersonnel(admin));
        assertEq(reg.evidenceCount(), 0);
    }

    function test_RevertWhen_ConstructorAdminIsZero() public {
        vm.expectRevert(abi.encodeWithSelector(SaksiRegistry.InvalidRecipient.selector, address(0)));
        new SaksiRegistry(address(0));
    }

    function test_AdminCanPauseAndUnpause() public {
        vm.prank(admin);
        reg.pause();
        assertTrue(reg.paused());
        vm.prank(admin);
        reg.unpause();
        assertFalse(reg.paused());
    }

    function test_RevertWhen_NonAdminPauses() public {
        vm.expectRevert(
            abi.encodeWithSelector(
                IAccessControl.AccessControlUnauthorizedAccount.selector, investigator, reg.DEFAULT_ADMIN_ROLE()
            )
        );
        vm.prank(investigator);
        reg.pause();
    }

    function test_RevertWhen_NonAdminUnpauses() public {
        vm.prank(admin);
        reg.pause();
        vm.expectRevert(
            abi.encodeWithSelector(
                IAccessControl.AccessControlUnauthorizedAccount.selector, custodianA, reg.DEFAULT_ADMIN_ROLE()
            )
        );
        vm.prank(custodianA);
        reg.unpause();
    }

    // --- registerEvidence ---------------------------------------------------

    function test_Register_StoresEvidence() public {
        vm.expectEmit(true, true, true, true, address(reg));
        emit SaksiRegistry.EvidenceRegistered(1, investigator, CASE_REF, FILE_HASH, META_HASH);
        uint256 id = _register();

        assertEq(id, 1);
        assertEq(reg.evidenceCount(), 1);
        assertEq(reg.evidenceIdByHash(FILE_HASH), 1);

        SaksiRegistry.Evidence memory e = reg.getEvidence(id);
        assertEq(e.caseRef, CASE_REF);
        assertEq(e.metadataHash, META_HASH);
        assertEq(e.fileHash, FILE_HASH);
        assertEq(e.holder, investigator);
        assertEq(e.pendingRecipient, address(0));
        assertEq(uint8(e.status), uint8(SaksiRegistry.Status.Stored));
        assertEq(e.registeredAt, block.timestamp);
        assertEq(e.discrepancyCount, 0);

        SaksiRegistry.CustodyRecord[] memory h = reg.getHistory(id);
        assertEq(h.length, 1);
        assertEq(uint8(h[0].action), uint8(SaksiRegistry.Action.Registered));
        assertEq(h[0].actor, investigator);
    }

    function test_RevertWhen_RegisterByCustodian() public {
        vm.expectRevert(
            abi.encodeWithSelector(
                IAccessControl.AccessControlUnauthorizedAccount.selector, custodianA, reg.INVESTIGATOR_ROLE()
            )
        );
        vm.prank(custodianA);
        reg.registerEvidence(CASE_REF, META_HASH, FILE_HASH);
    }

    function test_RevertWhen_RegisterByOutsider() public {
        vm.expectRevert(
            abi.encodeWithSelector(
                IAccessControl.AccessControlUnauthorizedAccount.selector, outsider, reg.INVESTIGATOR_ROLE()
            )
        );
        vm.prank(outsider);
        reg.registerEvidence(CASE_REF, META_HASH, FILE_HASH);
    }

    function test_RevertWhen_RegisterZeroHash() public {
        vm.expectRevert(SaksiRegistry.EmptyField.selector);
        vm.prank(investigator);
        reg.registerEvidence(CASE_REF, META_HASH, bytes32(0));
    }

    function test_RevertWhen_RegisterZeroCaseRef() public {
        vm.expectRevert(SaksiRegistry.EmptyField.selector);
        vm.prank(investigator);
        reg.registerEvidence(bytes32(0), META_HASH, FILE_HASH);
    }

    function test_Register_AllowsEmptyMetadata() public {
        vm.prank(investigator);
        uint256 id = reg.registerEvidence(CASE_REF, bytes32(0), FILE_HASH);
        assertEq(reg.getEvidence(id).metadataHash, bytes32(0));
    }

    /// Data perkara tidak tersimpan sebagai teks: event hanya memuat hash,
    /// dan caseRef menjadi topic sehingga bisa difilter per perkara.
    function test_Register_EventCarriesOnlyHashes() public {
        vm.recordLogs();
        _register();
        Vm.Log[] memory logs = vm.getRecordedLogs();
        assertEq(logs.length, 1);
        assertEq(logs[0].topics.length, 4);
        assertEq(logs[0].topics[0], SaksiRegistry.EvidenceRegistered.selector);
        assertEq(logs[0].topics[3], CASE_REF);
        assertEq(logs[0].data, abi.encode(FILE_HASH, META_HASH));
    }

    function test_RevertWhen_RegisterDuplicateHash() public {
        _register();
        vm.expectRevert(abi.encodeWithSelector(SaksiRegistry.DuplicateEvidence.selector, FILE_HASH, 1));
        vm.prank(investigator);
        reg.registerEvidence(keccak256("LP/999/XI/2026"), keccak256("Salinan"), FILE_HASH);
    }

    function test_RevertWhen_RegisterWhilePaused() public {
        vm.prank(admin);
        reg.pause();
        vm.expectRevert(Pausable.EnforcedPause.selector);
        vm.prank(investigator);
        reg.registerEvidence(CASE_REF, META_HASH, FILE_HASH);
    }

    // --- initiateTransfer ---------------------------------------------------

    function test_Initiate_SetsPendingRecipient() public {
        uint256 id = _register();
        vm.expectEmit(true, true, true, true, address(reg));
        emit SaksiRegistry.TransferInitiated(id, investigator, custodianA, "Kirim ke gudang bukti");
        vm.prank(investigator);
        reg.initiateTransfer(id, custodianA, "Kirim ke gudang bukti");

        SaksiRegistry.Evidence memory e = reg.getEvidence(id);
        assertEq(e.holder, investigator);
        assertEq(e.pendingRecipient, custodianA);
        assertEq(uint8(e.status), uint8(SaksiRegistry.Status.InTransfer));
        assertEq(reg.historyLength(id), 2);
    }

    function test_RevertWhen_InitiateByNonHolder() public {
        uint256 id = _register();
        vm.expectRevert(abi.encodeWithSelector(SaksiRegistry.NotHolder.selector, id, custodianA));
        vm.prank(custodianA);
        reg.initiateTransfer(id, custodianB, "");
    }

    function test_RevertWhen_InitiateToOutsider() public {
        uint256 id = _register();
        vm.expectRevert(abi.encodeWithSelector(SaksiRegistry.InvalidRecipient.selector, outsider));
        vm.prank(investigator);
        reg.initiateTransfer(id, outsider, "");
    }

    function test_RevertWhen_InitiateToAdmin() public {
        uint256 id = _register();
        vm.expectRevert(abi.encodeWithSelector(SaksiRegistry.InvalidRecipient.selector, admin));
        vm.prank(investigator);
        reg.initiateTransfer(id, admin, "");
    }

    function test_RevertWhen_InitiateToSelf() public {
        uint256 id = _register();
        vm.expectRevert(abi.encodeWithSelector(SaksiRegistry.InvalidRecipient.selector, investigator));
        vm.prank(investigator);
        reg.initiateTransfer(id, investigator, "");
    }

    function test_RevertWhen_InitiateWhileInTransfer() public {
        uint256 id = _registerAndInitiate();
        vm.expectRevert(
            abi.encodeWithSelector(SaksiRegistry.InvalidStatus.selector, id, SaksiRegistry.Status.InTransfer)
        );
        vm.prank(investigator);
        reg.initiateTransfer(id, custodianB, "");
    }

    function test_RevertWhen_InitiateUnknownEvidence() public {
        vm.expectRevert(abi.encodeWithSelector(SaksiRegistry.EvidenceNotFound.selector, 42));
        vm.prank(investigator);
        reg.initiateTransfer(42, custodianA, "");
    }

    function test_RevertWhen_InitiateNoteTooLong() public {
        uint256 id = _register();
        vm.expectRevert(abi.encodeWithSelector(SaksiRegistry.FieldTooLong.selector, 257, 256));
        vm.prank(investigator);
        reg.initiateTransfer(id, custodianA, string(new bytes(257)));
    }

    function test_RevertWhen_HolderLostRole() public {
        uint256 id = _register();
        vm.startPrank(admin);
        reg.revokeRole(reg.INVESTIGATOR_ROLE(), investigator);
        vm.stopPrank();
        vm.expectRevert(abi.encodeWithSelector(SaksiRegistry.NotPersonnel.selector, investigator));
        vm.prank(investigator);
        reg.initiateTransfer(id, custodianA, "");
    }

    function test_RevertWhen_InitiateWhilePaused() public {
        uint256 id = _register();
        vm.prank(admin);
        reg.pause();
        vm.expectRevert(Pausable.EnforcedPause.selector);
        vm.prank(investigator);
        reg.initiateTransfer(id, custodianA, "");
    }

    // --- acceptTransfer -----------------------------------------------------

    function test_Accept_MovesCustody() public {
        uint256 id = _registerAndInitiate();
        vm.expectEmit(true, true, true, true, address(reg));
        emit SaksiRegistry.TransferAccepted(id, investigator, custodianA);
        vm.prank(custodianA);
        assertTrue(reg.acceptTransfer(id, FILE_HASH));

        SaksiRegistry.Evidence memory e = reg.getEvidence(id);
        assertEq(e.holder, custodianA);
        assertEq(e.discrepancyCount, 0);
        assertEq(e.pendingRecipient, address(0));
        assertEq(uint8(e.status), uint8(SaksiRegistry.Status.Stored));

        SaksiRegistry.CustodyRecord[] memory h = reg.getHistory(id);
        assertEq(h.length, 3);
        assertEq(uint8(h[2].action), uint8(SaksiRegistry.Action.TransferAccepted));
        assertEq(h[2].actor, custodianA);
        assertEq(h[2].counterparty, investigator);
    }

    function test_Accept_TamperedFileRecordsDiscrepancy() public {
        uint256 id = _registerAndInitiate();
        vm.expectEmit(true, true, false, true, address(reg));
        emit SaksiRegistry.DiscrepancyRecorded(id, custodianA, FILE_HASH, TAMPERED_HASH);
        vm.prank(custodianA);
        bool accepted = reg.acceptTransfer(id, TAMPERED_HASH);
        assertFalse(accepted);

        // Serah-terima batal, bukti tetap pada pengirim, tanda permanen bertambah.
        SaksiRegistry.Evidence memory e = reg.getEvidence(id);
        assertEq(e.holder, investigator);
        assertEq(e.pendingRecipient, address(0));
        assertEq(uint8(e.status), uint8(SaksiRegistry.Status.Stored));
        assertEq(e.discrepancyCount, 1);
        assertEq(e.fileHash, FILE_HASH);

        SaksiRegistry.CustodyRecord[] memory h = reg.getHistory(id);
        assertEq(h.length, 3);
        assertEq(uint8(h[2].action), uint8(SaksiRegistry.Action.DiscrepancyRecorded));
        assertEq(h[2].actor, custodianA);
        assertEq(h[2].counterparty, investigator);
        assertEq(h[2].note, vm.toString(TAMPERED_HASH));
    }

    function test_Discrepancy_SenderCanRetryAndFlagStays() public {
        uint256 id = _registerAndInitiate();
        vm.prank(custodianA);
        reg.acceptTransfer(id, TAMPERED_HASH);

        // Pengirim boleh memulai serah-terima lagi, dan berkas asli diterima.
        vm.prank(investigator);
        reg.initiateTransfer(id, custodianA, "Kirim ulang berkas asli");
        vm.prank(custodianA);
        assertTrue(reg.acceptTransfer(id, FILE_HASH));

        SaksiRegistry.Evidence memory e = reg.getEvidence(id);
        assertEq(e.holder, custodianA);
        assertEq(e.discrepancyCount, 1);
        assertEq(reg.historyLength(id), 5);
    }

    function test_Discrepancy_SenderCanSendToAnotherCustodian() public {
        uint256 id = _registerAndInitiate();
        vm.prank(custodianA);
        reg.acceptTransfer(id, TAMPERED_HASH);
        vm.prank(investigator);
        reg.initiateTransfer(id, custodianB, "");
        vm.prank(custodianB);
        reg.acceptTransfer(id, TAMPERED_HASH);
        assertEq(reg.getEvidence(id).discrepancyCount, 2);
        assertEq(reg.getEvidence(id).holder, investigator);
    }

    function test_Discrepancy_CannotAcceptAfterwardsWithoutNewTransfer() public {
        uint256 id = _registerAndInitiate();
        vm.prank(custodianA);
        reg.acceptTransfer(id, TAMPERED_HASH);
        vm.expectRevert(abi.encodeWithSelector(SaksiRegistry.InvalidStatus.selector, id, SaksiRegistry.Status.Stored));
        vm.prank(custodianA);
        reg.acceptTransfer(id, FILE_HASH);
    }

    function test_RevertWhen_NonRecipientSubmitsWrongHash() public {
        uint256 id = _registerAndInitiate();
        address[3] memory callers = [custodianB, investigator, outsider];
        for (uint256 i; i < callers.length; i++) {
            vm.expectRevert(abi.encodeWithSelector(SaksiRegistry.NotPendingRecipient.selector, id, callers[i]));
            vm.prank(callers[i]);
            reg.acceptTransfer(id, TAMPERED_HASH);
        }
        // Tidak ada yang tercatat.
        assertEq(reg.getEvidence(id).discrepancyCount, 0);
        assertEq(reg.historyLength(id), 2);
    }

    function test_RevertWhen_RecipientLostRoleBeforeWrongHash() public {
        uint256 id = _registerAndInitiate();
        vm.startPrank(admin);
        reg.revokeRole(reg.CUSTODIAN_ROLE(), custodianA);
        vm.stopPrank();
        vm.expectRevert(abi.encodeWithSelector(SaksiRegistry.NotPersonnel.selector, custodianA));
        vm.prank(custodianA);
        reg.acceptTransfer(id, TAMPERED_HASH);
        assertEq(reg.getEvidence(id).discrepancyCount, 0);
    }

    function test_RevertWhen_WrongHashWhilePaused() public {
        uint256 id = _registerAndInitiate();
        vm.prank(admin);
        reg.pause();
        vm.expectRevert(Pausable.EnforcedPause.selector);
        vm.prank(custodianA);
        reg.acceptTransfer(id, TAMPERED_HASH);
        assertEq(reg.getEvidence(id).discrepancyCount, 0);
    }

    function test_RevertWhen_AcceptByWrongCustodian() public {
        uint256 id = _registerAndInitiate();
        vm.expectRevert(abi.encodeWithSelector(SaksiRegistry.NotPendingRecipient.selector, id, custodianB));
        vm.prank(custodianB);
        reg.acceptTransfer(id, FILE_HASH);
    }

    function test_RevertWhen_AcceptWithoutTransfer() public {
        uint256 id = _register();
        vm.expectRevert(abi.encodeWithSelector(SaksiRegistry.InvalidStatus.selector, id, SaksiRegistry.Status.Stored));
        vm.prank(custodianA);
        reg.acceptTransfer(id, FILE_HASH);
    }

    function test_RevertWhen_RecipientLostRoleBeforeAccept() public {
        uint256 id = _registerAndInitiate();
        vm.startPrank(admin);
        reg.revokeRole(reg.CUSTODIAN_ROLE(), custodianA);
        vm.stopPrank();
        vm.expectRevert(abi.encodeWithSelector(SaksiRegistry.NotPersonnel.selector, custodianA));
        vm.prank(custodianA);
        reg.acceptTransfer(id, FILE_HASH);
    }

    function test_RevertWhen_AcceptWhilePaused() public {
        uint256 id = _registerAndInitiate();
        vm.prank(admin);
        reg.pause();
        vm.expectRevert(Pausable.EnforcedPause.selector);
        vm.prank(custodianA);
        reg.acceptTransfer(id, FILE_HASH);
    }

    // --- rejectTransfer -----------------------------------------------------

    function test_Reject_KeepsSenderAsHolder() public {
        uint256 id = _registerAndInitiate();
        vm.expectEmit(true, true, true, true, address(reg));
        emit SaksiRegistry.TransferRejected(id, investigator, custodianA, "Segel rusak");
        vm.prank(custodianA);
        reg.rejectTransfer(id, "Segel rusak");

        SaksiRegistry.Evidence memory e = reg.getEvidence(id);
        assertEq(e.holder, investigator);
        assertEq(e.pendingRecipient, address(0));
        assertEq(uint8(e.status), uint8(SaksiRegistry.Status.Stored));
        assertEq(reg.getHistory(id)[2].note, "Segel rusak");
    }

    function test_RevertWhen_RejectByNonRecipient() public {
        uint256 id = _registerAndInitiate();
        vm.expectRevert(abi.encodeWithSelector(SaksiRegistry.NotPendingRecipient.selector, id, investigator));
        vm.prank(investigator);
        reg.rejectTransfer(id, "");
    }

    function test_RevertWhen_RejectNoteTooLong() public {
        uint256 id = _registerAndInitiate();
        vm.expectRevert(abi.encodeWithSelector(SaksiRegistry.FieldTooLong.selector, 257, 256));
        vm.prank(custodianA);
        reg.rejectTransfer(id, string(new bytes(257)));
    }

    // --- cancelTransfer -----------------------------------------------------

    function test_Cancel_RestoresStored() public {
        uint256 id = _registerAndInitiate();
        vm.expectEmit(true, true, true, true, address(reg));
        emit SaksiRegistry.TransferCancelled(id, investigator, custodianA);
        vm.prank(investigator);
        reg.cancelTransfer(id);

        SaksiRegistry.Evidence memory e = reg.getEvidence(id);
        assertEq(e.holder, investigator);
        assertEq(e.pendingRecipient, address(0));
        assertEq(uint8(e.status), uint8(SaksiRegistry.Status.Stored));

        // pending recipient can no longer accept
        vm.expectRevert(abi.encodeWithSelector(SaksiRegistry.InvalidStatus.selector, id, SaksiRegistry.Status.Stored));
        vm.prank(custodianA);
        reg.acceptTransfer(id, FILE_HASH);
    }

    function test_RevertWhen_CancelByRecipient() public {
        uint256 id = _registerAndInitiate();
        vm.expectRevert(abi.encodeWithSelector(SaksiRegistry.NotHolder.selector, id, custodianA));
        vm.prank(custodianA);
        reg.cancelTransfer(id);
    }

    function test_RevertWhen_CancelWithoutTransfer() public {
        uint256 id = _register();
        vm.expectRevert(abi.encodeWithSelector(SaksiRegistry.InvalidStatus.selector, id, SaksiRegistry.Status.Stored));
        vm.prank(investigator);
        reg.cancelTransfer(id);
    }

    // --- closeEvidence ------------------------------------------------------

    function test_Close_IsFinal() public {
        uint256 id = _registerToProsecutor();
        vm.expectEmit(true, true, false, true, address(reg));
        emit SaksiRegistry.EvidenceClosed(id, prosecutor, "Perkara inkracht");
        vm.prank(prosecutor);
        reg.closeEvidence(id, "Perkara inkracht");
        assertEq(uint8(_status(id)), uint8(SaksiRegistry.Status.Closed));

        bytes memory err = abi.encodeWithSelector(SaksiRegistry.InvalidStatus.selector, id, SaksiRegistry.Status.Closed);
        vm.startPrank(prosecutor);
        vm.expectRevert(err);
        reg.initiateTransfer(id, custodianA, "");
        vm.expectRevert(err);
        reg.closeEvidence(id, "");
        vm.expectRevert(err);
        reg.cancelTransfer(id);
        vm.stopPrank();
    }

    function test_RevertWhen_CloseByNonHolder() public {
        uint256 id = _register();
        vm.expectRevert(abi.encodeWithSelector(SaksiRegistry.NotHolder.selector, id, custodianA));
        vm.prank(custodianA);
        reg.closeEvidence(id, "");
    }

    function test_RevertWhen_CloseWhileInTransfer() public {
        uint256 id = _registerAndInitiate();
        vm.expectRevert(
            abi.encodeWithSelector(SaksiRegistry.InvalidStatus.selector, id, SaksiRegistry.Status.InTransfer)
        );
        vm.prank(investigator);
        reg.closeEvidence(id, "");
    }

    function test_RevertWhen_CloseNoteTooLong() public {
        uint256 id = _registerToProsecutor();
        vm.expectRevert(abi.encodeWithSelector(SaksiRegistry.FieldTooLong.selector, 257, 256));
        vm.prank(prosecutor);
        reg.closeEvidence(id, string(new bytes(257)));
    }

    /// Penyidik, Gudang Bukti, dan Lab Forensik tidak boleh menutup bukti meski memegangnya.
    function test_RevertWhen_CloseByNonCloserRoles() public {
        uint256 id = _register();
        vm.expectRevert(abi.encodeWithSelector(SaksiRegistry.NotAuthorizedToClose.selector, investigator));
        vm.prank(investigator);
        reg.closeEvidence(id, "");

        _handOver(id, investigator, custodianA);
        vm.expectRevert(abi.encodeWithSelector(SaksiRegistry.NotAuthorizedToClose.selector, custodianA));
        vm.prank(custodianA);
        reg.closeEvidence(id, "");

        _handOver(id, custodianA, custodianB);
        vm.expectRevert(abi.encodeWithSelector(SaksiRegistry.NotAuthorizedToClose.selector, custodianB));
        vm.prank(custodianB);
        reg.closeEvidence(id, "");

        assertEq(uint8(_status(id)), uint8(SaksiRegistry.Status.Stored));
        assertEq(reg.historyLength(id), 5);
    }

    function test_Close_ByCourt() public {
        uint256 id = _register();
        _handOver(id, investigator, court);
        vm.expectEmit(true, true, false, true, address(reg));
        emit SaksiRegistry.EvidenceClosed(id, court, "Dirampas untuk dimusnahkan");
        vm.prank(court);
        reg.closeEvidence(id, "Dirampas untuk dimusnahkan");
        assertEq(uint8(_status(id)), uint8(SaksiRegistry.Status.Closed));
    }

    /// Jaksa yang tidak memegang bukti tetap ditolak sebagai bukan pemegang.
    function test_RevertWhen_CloseByProsecutorNotHolder() public {
        uint256 id = _register();
        vm.expectRevert(abi.encodeWithSelector(SaksiRegistry.NotHolder.selector, id, prosecutor));
        vm.prank(prosecutor);
        reg.closeEvidence(id, "");
    }

    /// Bukti yang ditutup tidak lagi menahan pemegangnya di perkara.
    function test_Close_ReleasesActiveCustody() public {
        uint256 id = _registerToProsecutor();
        assertEq(_custody(prosecutor), 1);
        vm.prank(prosecutor);
        reg.closeEvidence(id, "");
        assertEq(_custody(prosecutor), 0);
        vm.prank(admin);
        reg.unassignFromCase(CASE_REF, prosecutor);
        assertFalse(reg.isCaseMember(CASE_REF, prosecutor));
    }

    // --- views ----------------------------------------------------------------

    function test_VerifyIntegrity() public {
        uint256 id = _register();
        assertTrue(reg.verifyIntegrity(id, FILE_HASH));
        assertFalse(reg.verifyIntegrity(id, TAMPERED_HASH));
    }

    function test_RevertWhen_ViewUnknownEvidence() public {
        bytes memory err = abi.encodeWithSelector(SaksiRegistry.EvidenceNotFound.selector, 7);
        vm.expectRevert(err);
        reg.getEvidence(7);
        vm.expectRevert(err);
        reg.getHistory(7);
        vm.expectRevert(err);
        reg.historyLength(7);
        vm.expectRevert(err);
        reg.verifyIntegrity(7, FILE_HASH);
    }

    // --- full scenario ----------------------------------------------------------

    function test_FullChainOfCustody() public {
        uint256 id = _register();

        vm.prank(investigator);
        reg.initiateTransfer(id, custodianA, "Ke gudang bukti");
        vm.prank(custodianA);
        reg.acceptTransfer(id, FILE_HASH);

        vm.prank(custodianA);
        reg.initiateTransfer(id, custodianB, "Ke lab forensik");
        vm.prank(custodianB);
        reg.acceptTransfer(id, TAMPERED_HASH);

        vm.prank(custodianA);
        reg.initiateTransfer(id, custodianB, "Ke lab forensik, kirim ulang");
        vm.prank(custodianB);
        reg.rejectTransfer(id, "Label tidak sesuai");

        vm.prank(custodianA);
        reg.initiateTransfer(id, custodianB, "Ke lab forensik, label diperbaiki");
        vm.prank(custodianB);
        reg.acceptTransfer(id, FILE_HASH);

        // Lab Forensik tidak boleh menutup; bukti dikirim ke Jaksa yang menutupnya.
        vm.expectRevert(abi.encodeWithSelector(SaksiRegistry.NotAuthorizedToClose.selector, custodianB));
        vm.prank(custodianB);
        reg.closeEvidence(id, "Analisis selesai");

        vm.prank(custodianB);
        reg.initiateTransfer(id, prosecutor, "Hasil analisis ke Jaksa");
        vm.prank(prosecutor);
        reg.acceptTransfer(id, FILE_HASH);

        vm.prank(prosecutor);
        reg.closeEvidence(id, "Putusan berkekuatan hukum tetap");

        SaksiRegistry.CustodyRecord[] memory h = reg.getHistory(id);
        assertEq(h.length, 12);
        SaksiRegistry.Action[12] memory expected = [
            SaksiRegistry.Action.Registered,
            SaksiRegistry.Action.TransferInitiated,
            SaksiRegistry.Action.TransferAccepted,
            SaksiRegistry.Action.TransferInitiated,
            SaksiRegistry.Action.DiscrepancyRecorded,
            SaksiRegistry.Action.TransferInitiated,
            SaksiRegistry.Action.TransferRejected,
            SaksiRegistry.Action.TransferInitiated,
            SaksiRegistry.Action.TransferAccepted,
            SaksiRegistry.Action.TransferInitiated,
            SaksiRegistry.Action.TransferAccepted,
            SaksiRegistry.Action.Closed
        ];
        for (uint256 i; i < 12; i++) {
            assertEq(uint8(h[i].action), uint8(expected[i]));
        }
        assertEq(reg.getEvidence(id).holder, prosecutor);
        assertEq(reg.getEvidence(id).discrepancyCount, 1);
        // Tidak ada lagi bukti aktif perkara ini.
        assertEq(_custody(investigator) + _custody(custodianA) + _custody(custodianB) + _custody(prosecutor), 0);
    }

    // --- fuzz -----------------------------------------------------------------

    function testFuzz_Register(bytes32 fileHash, bytes32 caseRef, bytes32 metadataHash) public {
        vm.assume(fileHash != bytes32(0) && caseRef != bytes32(0));

        vm.prank(investigator);
        uint256 id = reg.registerEvidence(caseRef, metadataHash, fileHash);

        SaksiRegistry.Evidence memory e = reg.getEvidence(id);
        assertEq(e.fileHash, fileHash);
        assertEq(e.caseRef, caseRef);
        assertEq(e.metadataHash, metadataHash);
        assertEq(reg.evidenceIdByHash(fileHash), id);
        assertTrue(reg.verifyIntegrity(id, fileHash));
    }

    function testFuzz_AnyWrongHashRecordsDiscrepancy(bytes32 wrongHash) public {
        vm.assume(wrongHash != FILE_HASH);
        uint256 id = _registerAndInitiate();
        vm.expectEmit(true, true, false, true, address(reg));
        emit SaksiRegistry.DiscrepancyRecorded(id, custodianA, FILE_HASH, wrongHash);
        vm.prank(custodianA);
        assertFalse(reg.acceptTransfer(id, wrongHash));
        assertEq(reg.getEvidence(id).holder, investigator);
        assertEq(reg.getEvidence(id).discrepancyCount, 1);
    }

    function testFuzz_RevertWhen_NonPersonnelIsRecipient(address to) public {
        vm.assume(!reg.isPersonnel(to));
        uint256 id = _register();
        vm.expectRevert(abi.encodeWithSelector(SaksiRegistry.InvalidRecipient.selector, to));
        vm.prank(investigator);
        reg.initiateTransfer(id, to, "");
    }

    // --- peran per instansi -------------------------------------------------------

    function test_Roles_AreDistinctAndNamed() public view {
        bytes32[5] memory roles = [
            reg.INVESTIGATOR_ROLE(), reg.CUSTODIAN_ROLE(), reg.FORENSIC_ROLE(), reg.PROSECUTOR_ROLE(), reg.COURT_ROLE()
        ];
        assertEq(roles[2], keccak256("FORENSIC_ROLE"));
        assertEq(roles[3], keccak256("PROSECUTOR_ROLE"));
        assertEq(roles[4], keccak256("COURT_ROLE"));
        for (uint256 i; i < roles.length; i++) {
            assertTrue(roles[i] != reg.DEFAULT_ADMIN_ROLE());
            for (uint256 j = i + 1; j < roles.length; j++) {
                assertTrue(roles[i] != roles[j]);
            }
        }
    }

    /// Setiap peran instansi saja sudah cukup untuk menjadi personel; mencabutnya menghapus status itu.
    function test_IsPersonnel_EachRole() public {
        bytes32[5] memory roles = [
            reg.INVESTIGATOR_ROLE(), reg.CUSTODIAN_ROLE(), reg.FORENSIC_ROLE(), reg.PROSECUTOR_ROLE(), reg.COURT_ROLE()
        ];
        for (uint256 i; i < roles.length; i++) {
            address account = makeAddr(string.concat("personel-", vm.toString(i)));
            assertFalse(reg.isPersonnel(account));
            vm.prank(admin);
            reg.grantRole(roles[i], account);
            assertTrue(reg.isPersonnel(account));
            vm.prank(admin);
            reg.revokeRole(roles[i], account);
            assertFalse(reg.isPersonnel(account));
        }
        assertFalse(reg.isPersonnel(admin));
        assertFalse(reg.isPersonnel(outsider));
    }

    function test_RevertWhen_RegisterByNewRoles() public {
        address[4] memory callers = [custodianB, prosecutor, court, admin];
        for (uint256 i; i < callers.length; i++) {
            vm.expectRevert(
                abi.encodeWithSelector(
                    IAccessControl.AccessControlUnauthorizedAccount.selector, callers[i], reg.INVESTIGATOR_ROLE()
                )
            );
            vm.prank(callers[i]);
            reg.registerEvidence(CASE_REF, META_HASH, FILE_HASH);
        }
    }

    // --- keanggotaan perkara: pendaftaran ---------------------------------------------

    function test_Register_FirstRegistrantAutoAssigned() public {
        assertEq(reg.caseMemberCount(NEW_CASE), 0);
        vm.expectEmit(true, true, true, true, address(reg));
        emit SaksiRegistry.CaseMemberAssigned(NEW_CASE, investigator2, investigator2);
        vm.expectEmit(true, true, true, true, address(reg));
        emit SaksiRegistry.EvidenceRegistered(1, investigator2, NEW_CASE, FILE_HASH, META_HASH);
        vm.prank(investigator2);
        reg.registerEvidence(NEW_CASE, META_HASH, FILE_HASH);

        assertTrue(reg.isCaseMember(NEW_CASE, investigator2));
        assertEq(reg.caseMemberCount(NEW_CASE), 1);
        assertEq(reg.activeCustodyCount(NEW_CASE, investigator2), 1);

        // Bukti kedua pada perkara yang sama tidak menambah anggota.
        vm.recordLogs();
        vm.prank(investigator2);
        reg.registerEvidence(NEW_CASE, META_HASH, TAMPERED_HASH);
        assertEq(vm.getRecordedLogs().length, 1);
        assertEq(reg.caseMemberCount(NEW_CASE), 1);
        assertEq(reg.activeCustodyCount(NEW_CASE, investigator2), 2);
    }

    function test_RevertWhen_RegisterByNonMemberOnExistingCase() public {
        vm.expectRevert(abi.encodeWithSelector(SaksiRegistry.NotCaseMember.selector, CASE_REF, investigator2));
        vm.prank(investigator2);
        reg.registerEvidence(CASE_REF, META_HASH, FILE_HASH);
        assertEq(reg.evidenceCount(), 0);
    }

    /// Perkara yang anggotanya hanya diisi Admin (tanpa pendaftaran) juga menolak non-anggota.
    function test_RevertWhen_RegisterOnAdminCreatedCaseByNonMember() public {
        vm.prank(admin);
        reg.assignToCase(NEW_CASE, custodianA);
        vm.expectRevert(abi.encodeWithSelector(SaksiRegistry.NotCaseMember.selector, NEW_CASE, investigator));
        vm.prank(investigator);
        reg.registerEvidence(NEW_CASE, META_HASH, FILE_HASH);
    }

    // --- assignToCase --------------------------------------------------------------

    function test_Assign_ByAdmin() public {
        vm.expectEmit(true, true, true, true, address(reg));
        emit SaksiRegistry.CaseMemberAssigned(NEW_CASE, custodianA, admin);
        vm.prank(admin);
        reg.assignToCase(NEW_CASE, custodianA);
        assertTrue(reg.isCaseMember(NEW_CASE, custodianA));
        assertEq(reg.caseMemberCount(NEW_CASE), 1);
        assertEq(reg.caseMemberCount(CASE_REF), 5);
    }

    function test_Assign_ByInvestigatorMember() public {
        vm.expectEmit(true, true, true, true, address(reg));
        emit SaksiRegistry.CaseMemberAssigned(CASE_REF, otherCustodian, investigator);
        vm.prank(investigator);
        reg.assignToCase(CASE_REF, otherCustodian);
        assertTrue(reg.isCaseMember(CASE_REF, otherCustodian));
        assertEq(reg.caseMemberCount(CASE_REF), 6);

        // Anggota baru langsung bisa menerima serah-terima.
        uint256 id = _register();
        _handOver(id, investigator, otherCustodian);
        assertEq(reg.getEvidence(id).holder, otherCustodian);
    }

    function test_RevertWhen_AssignByInvestigatorNonMember() public {
        vm.expectRevert(abi.encodeWithSelector(SaksiRegistry.NotCaseMember.selector, CASE_REF, investigator2));
        vm.prank(investigator2);
        reg.assignToCase(CASE_REF, otherCustodian);
    }

    /// Anggota perkara yang bukan Penyidik, serta akun tanpa peran, tidak boleh menugaskan.
    function test_RevertWhen_AssignByNonInvestigator() public {
        address[5] memory callers = [custodianA, custodianB, prosecutor, court, outsider];
        for (uint256 i; i < callers.length; i++) {
            vm.expectRevert(abi.encodeWithSelector(SaksiRegistry.NotAuthorizedToAssign.selector, callers[i]));
            vm.prank(callers[i]);
            reg.assignToCase(CASE_REF, otherCustodian);
        }
    }

    function test_RevertWhen_AssignByInvestigatorWhoLostRole() public {
        vm.startPrank(admin);
        reg.revokeRole(reg.INVESTIGATOR_ROLE(), investigator);
        vm.stopPrank();
        vm.expectRevert(abi.encodeWithSelector(SaksiRegistry.NotAuthorizedToAssign.selector, investigator));
        vm.prank(investigator);
        reg.assignToCase(CASE_REF, otherCustodian);
    }

    function test_RevertWhen_AssignNonPersonnel() public {
        vm.expectRevert(abi.encodeWithSelector(SaksiRegistry.NotPersonnel.selector, outsider));
        vm.prank(admin);
        reg.assignToCase(CASE_REF, outsider);
        vm.expectRevert(abi.encodeWithSelector(SaksiRegistry.NotPersonnel.selector, admin));
        vm.prank(investigator);
        reg.assignToCase(CASE_REF, admin);
    }

    function test_RevertWhen_AssignAlreadyMember() public {
        vm.expectRevert(abi.encodeWithSelector(SaksiRegistry.AlreadyCaseMember.selector, CASE_REF, custodianA));
        vm.prank(admin);
        reg.assignToCase(CASE_REF, custodianA);
    }

    function test_RevertWhen_AssignZeroCaseRef() public {
        vm.expectRevert(SaksiRegistry.EmptyField.selector);
        vm.prank(admin);
        reg.assignToCase(bytes32(0), custodianA);
    }

    function test_RevertWhen_AssignWhilePaused() public {
        vm.prank(admin);
        reg.pause();
        vm.expectRevert(Pausable.EnforcedPause.selector);
        vm.prank(investigator);
        reg.assignToCase(CASE_REF, otherCustodian);
        vm.expectRevert(Pausable.EnforcedPause.selector);
        vm.prank(admin);
        reg.assignToCase(CASE_REF, otherCustodian);
    }

    // --- unassignFromCase ------------------------------------------------------------

    function test_Unassign_ByAdmin() public {
        vm.expectEmit(true, true, true, true, address(reg));
        emit SaksiRegistry.CaseMemberUnassigned(CASE_REF, custodianA, admin);
        vm.prank(admin);
        reg.unassignFromCase(CASE_REF, custodianA);
        assertFalse(reg.isCaseMember(CASE_REF, custodianA));
        assertEq(reg.caseMemberCount(CASE_REF), 4);

        // Setelah dicabut, tidak bisa lagi dikirimi bukti perkara ini.
        uint256 id = _register();
        vm.expectRevert(abi.encodeWithSelector(SaksiRegistry.NotCaseMember.selector, CASE_REF, custodianA));
        vm.prank(investigator);
        reg.initiateTransfer(id, custodianA, "");
    }

    function test_RevertWhen_UnassignHolder() public {
        _register();
        vm.expectRevert(abi.encodeWithSelector(SaksiRegistry.CaseMemberHasCustody.selector, CASE_REF, investigator));
        vm.prank(admin);
        reg.unassignFromCase(CASE_REF, investigator);
    }

    function test_RevertWhen_UnassignPendingRecipient() public {
        uint256 id = _registerAndInitiate();
        vm.expectRevert(abi.encodeWithSelector(SaksiRegistry.CaseMemberHasCustody.selector, CASE_REF, custodianA));
        vm.prank(admin);
        reg.unassignFromCase(CASE_REF, custodianA);

        // Setelah serah-terima ditolak, calon penerima tidak lagi tertahan.
        vm.prank(custodianA);
        reg.rejectTransfer(id, "Bukan wewenang gudang");
        assertEq(_custody(custodianA), 0);
        vm.prank(admin);
        reg.unassignFromCase(CASE_REF, custodianA);
        assertFalse(reg.isCaseMember(CASE_REF, custodianA));
    }

    /// Hitungan kustodi aktif mengikuti setiap jalur: terima, hash salah, batal.
    function test_ActiveCustodyCount_TracksEveryPath() public {
        uint256 id = _registerAndInitiate();
        assertEq(_custody(investigator), 1);
        assertEq(_custody(custodianA), 1);

        vm.prank(custodianA);
        reg.acceptTransfer(id, TAMPERED_HASH);
        assertEq(_custody(investigator), 1);
        assertEq(_custody(custodianA), 0);

        vm.prank(investigator);
        reg.initiateTransfer(id, custodianB, "");
        vm.prank(investigator);
        reg.cancelTransfer(id);
        assertEq(_custody(custodianB), 0);

        _handOver(id, investigator, custodianA);
        assertEq(_custody(investigator), 0);
        assertEq(_custody(custodianA), 1);
    }

    function test_RevertWhen_UnassignNonMember() public {
        vm.expectRevert(abi.encodeWithSelector(SaksiRegistry.NotCaseMember.selector, CASE_REF, otherCustodian));
        vm.prank(admin);
        reg.unassignFromCase(CASE_REF, otherCustodian);
    }

    function test_RevertWhen_UnassignByNonAdmin() public {
        vm.expectRevert(
            abi.encodeWithSelector(
                IAccessControl.AccessControlUnauthorizedAccount.selector, investigator, reg.DEFAULT_ADMIN_ROLE()
            )
        );
        vm.prank(investigator);
        reg.unassignFromCase(CASE_REF, custodianA);
    }

    function test_RevertWhen_UnassignWhilePaused() public {
        vm.prank(admin);
        reg.pause();
        vm.expectRevert(Pausable.EnforcedPause.selector);
        vm.prank(admin);
        reg.unassignFromCase(CASE_REF, custodianA);
    }

    // --- serah-terima dan keanggotaan -------------------------------------------------

    function test_RevertWhen_InitiateToNonMember() public {
        uint256 id = _register();
        vm.expectRevert(abi.encodeWithSelector(SaksiRegistry.NotCaseMember.selector, CASE_REF, otherCustodian));
        vm.prank(investigator);
        reg.initiateTransfer(id, otherCustodian, "");
        assertEq(reg.historyLength(id), 1);
    }

    /// Lapisan pengaman: unassignFromCase sudah menolak calon penerima, jadi keadaan ini dibuat
    /// langsung lewat storage. Penerima yang bukan lagi anggota ditolak (revert, bukan discrepancy).
    function test_RevertWhen_AcceptOrRejectByRemovedMember() public {
        uint256 id = _registerAndInitiate();
        _slots.target(address(reg))
            .sig(reg.isCaseMember.selector)
            .with_key(CASE_REF)
            .with_key(custodianA)
            .checked_write(false);
        assertFalse(reg.isCaseMember(CASE_REF, custodianA));

        bytes memory err = abi.encodeWithSelector(SaksiRegistry.NotCaseMember.selector, CASE_REF, custodianA);
        vm.startPrank(custodianA);
        vm.expectRevert(err);
        reg.acceptTransfer(id, TAMPERED_HASH);
        vm.expectRevert(err);
        reg.acceptTransfer(id, FILE_HASH);
        vm.expectRevert(err);
        reg.rejectTransfer(id, "");
        vm.stopPrank();
        assertEq(reg.getEvidence(id).discrepancyCount, 0);
        assertEq(reg.historyLength(id), 2);
    }

    // --- reassignCustody ---------------------------------------------------------------

    function test_Reassign_FromStored() public {
        uint256 id = _register();
        vm.expectEmit(true, true, true, true, address(reg));
        emit SaksiRegistry.CustodyReassigned(id, investigator, custodianA, admin, "Penyidik dimutasi");
        vm.prank(admin);
        reg.reassignCustody(id, custodianA, "Penyidik dimutasi");

        SaksiRegistry.Evidence memory e = reg.getEvidence(id);
        assertEq(e.holder, custodianA);
        assertEq(e.pendingRecipient, address(0));
        assertEq(uint8(e.status), uint8(SaksiRegistry.Status.Stored));
        assertEq(_custody(investigator), 0);
        assertEq(_custody(custodianA), 1);

        SaksiRegistry.CustodyRecord[] memory h = reg.getHistory(id);
        assertEq(h.length, 2);
        assertEq(uint8(h[1].action), uint8(SaksiRegistry.Action.CustodyReassigned));
        assertEq(uint8(SaksiRegistry.Action.CustodyReassigned), 7);
        assertEq(h[1].actor, admin);
        assertEq(h[1].counterparty, investigator);
        assertEq(h[1].note, "Penyidik dimutasi");
    }

    function test_Reassign_FromInTransferCancelsPending() public {
        uint256 id = _register();
        vm.prank(investigator);
        reg.initiateTransfer(id, custodianB, "");
        assertEq(_custody(custodianB), 1);

        vm.prank(admin);
        reg.reassignCustody(id, custodianA, "Lab ditutup sementara");

        SaksiRegistry.Evidence memory e = reg.getEvidence(id);
        assertEq(e.holder, custodianA);
        assertEq(e.pendingRecipient, address(0));
        assertEq(uint8(e.status), uint8(SaksiRegistry.Status.Stored));
        assertEq(_custody(investigator), 0);
        assertEq(_custody(custodianB), 0);
        assertEq(_custody(custodianA), 1);

        // Calon penerima lama tidak bisa lagi menerima.
        vm.expectRevert(abi.encodeWithSelector(SaksiRegistry.InvalidStatus.selector, id, SaksiRegistry.Status.Stored));
        vm.prank(custodianB);
        reg.acceptTransfer(id, FILE_HASH);
    }

    function test_Reassign_ToPendingRecipient() public {
        uint256 id = _registerAndInitiate();
        vm.prank(admin);
        reg.reassignCustody(id, custodianA, "Langsung ke gudang");
        assertEq(reg.getEvidence(id).holder, custodianA);
        assertEq(_custody(custodianA), 1);
        assertEq(_custody(investigator), 0);
    }

    /// Skenario utama pemulihan: pemegang kehilangan peran, bukti dipulihkan lalu alur berlanjut.
    function test_Reassign_RecoversEvidenceFromRevokedHolder() public {
        uint256 id = _register();
        vm.startPrank(admin);
        reg.revokeRole(reg.INVESTIGATOR_ROLE(), investigator);
        vm.stopPrank();

        vm.expectRevert(abi.encodeWithSelector(SaksiRegistry.NotPersonnel.selector, investigator));
        vm.prank(investigator);
        reg.initiateTransfer(id, custodianA, "");

        vm.prank(admin);
        reg.reassignCustody(id, custodianA, "Peran penyidik dicabut (mutasi)");
        _handOver(id, custodianA, prosecutor);
        vm.prank(prosecutor);
        reg.closeEvidence(id, "Selesai");
        assertEq(uint8(_status(id)), uint8(SaksiRegistry.Status.Closed));

        // Pemegang lama tidak lagi tertahan di perkara.
        vm.prank(admin);
        reg.unassignFromCase(CASE_REF, investigator);
    }

    function test_RevertWhen_ReassignByNonAdmin() public {
        uint256 id = _register();
        vm.expectRevert(
            abi.encodeWithSelector(
                IAccessControl.AccessControlUnauthorizedAccount.selector, investigator, reg.DEFAULT_ADMIN_ROLE()
            )
        );
        vm.prank(investigator);
        reg.reassignCustody(id, custodianA, "alasan");
    }

    function test_RevertWhen_ReassignWhilePaused() public {
        uint256 id = _register();
        vm.startPrank(admin);
        reg.pause();
        vm.expectRevert(Pausable.EnforcedPause.selector);
        reg.reassignCustody(id, custodianA, "alasan");
        vm.stopPrank();
    }

    function test_RevertWhen_ReassignUnknownEvidence() public {
        vm.expectRevert(abi.encodeWithSelector(SaksiRegistry.EvidenceNotFound.selector, 9));
        vm.prank(admin);
        reg.reassignCustody(9, custodianA, "alasan");
    }

    function test_RevertWhen_ReassignClosed() public {
        uint256 id = _registerToProsecutor();
        vm.prank(prosecutor);
        reg.closeEvidence(id, "");
        vm.expectRevert(abi.encodeWithSelector(SaksiRegistry.InvalidStatus.selector, id, SaksiRegistry.Status.Closed));
        vm.prank(admin);
        reg.reassignCustody(id, custodianA, "alasan");
    }

    function test_RevertWhen_ReassignToCurrentHolder() public {
        uint256 id = _register();
        vm.expectRevert(abi.encodeWithSelector(SaksiRegistry.InvalidRecipient.selector, investigator));
        vm.prank(admin);
        reg.reassignCustody(id, investigator, "alasan");
    }

    function test_RevertWhen_ReassignToNonPersonnel() public {
        uint256 id = _register();
        vm.startPrank(admin);
        vm.expectRevert(abi.encodeWithSelector(SaksiRegistry.InvalidRecipient.selector, outsider));
        reg.reassignCustody(id, outsider, "alasan");
        vm.expectRevert(abi.encodeWithSelector(SaksiRegistry.InvalidRecipient.selector, admin));
        reg.reassignCustody(id, admin, "alasan");
        vm.stopPrank();
    }

    function test_RevertWhen_ReassignToNonMember() public {
        uint256 id = _register();
        vm.expectRevert(abi.encodeWithSelector(SaksiRegistry.NotCaseMember.selector, CASE_REF, otherCustodian));
        vm.prank(admin);
        reg.reassignCustody(id, otherCustodian, "alasan");
    }

    function test_RevertWhen_ReassignEmptyReason() public {
        uint256 id = _register();
        vm.expectRevert(SaksiRegistry.EmptyField.selector);
        vm.prank(admin);
        reg.reassignCustody(id, custodianA, "");
    }

    function test_RevertWhen_ReassignReasonTooLong() public {
        uint256 id = _register();
        vm.expectRevert(abi.encodeWithSelector(SaksiRegistry.FieldTooLong.selector, 257, 256));
        vm.prank(admin);
        reg.reassignCustody(id, custodianA, string(new bytes(257)));
    }

    // --- fuzz: fungsi baru ----------------------------------------------------------------

    function testFuzz_AssignThenUnassign(bytes32 caseRef, address account, uint8 roleIdx) public {
        vm.assume(caseRef != bytes32(0) && caseRef != CASE_REF);
        bytes32[5] memory roles = [
            reg.INVESTIGATOR_ROLE(), reg.CUSTODIAN_ROLE(), reg.FORENSIC_ROLE(), reg.PROSECUTOR_ROLE(), reg.COURT_ROLE()
        ];
        vm.prank(admin);
        reg.grantRole(roles[roleIdx % 5], account);

        vm.prank(admin);
        reg.assignToCase(caseRef, account);
        assertTrue(reg.isCaseMember(caseRef, account));
        assertEq(reg.caseMemberCount(caseRef), 1);

        vm.prank(admin);
        reg.unassignFromCase(caseRef, account);
        assertFalse(reg.isCaseMember(caseRef, account));
        assertEq(reg.caseMemberCount(caseRef), 0);
    }

    function testFuzz_RevertWhen_NonMemberIsRecipient(address to) public {
        vm.assume(!reg.isCaseMember(CASE_REF, to) && to != address(0));
        bytes32 role = reg.CUSTODIAN_ROLE();
        vm.prank(admin);
        reg.grantRole(role, to);
        uint256 id = _register();
        vm.expectRevert(abi.encodeWithSelector(SaksiRegistry.NotCaseMember.selector, CASE_REF, to));
        vm.prank(investigator);
        reg.initiateTransfer(id, to, "");
    }

    /// Alasan pemulihan diterima jika panjangnya 1..MAX_TEXT_LENGTH, selain itu ditolak.
    function testFuzz_ReassignReasonLength(uint256 length, bool fromTransfer) public {
        length = bound(length, 0, 400);
        uint256 id = fromTransfer ? _registerAndInitiate() : _register();
        string memory reason = string(new bytes(length));
        if (length == 0) vm.expectRevert(SaksiRegistry.EmptyField.selector);
        else if (length > 256) vm.expectRevert(abi.encodeWithSelector(SaksiRegistry.FieldTooLong.selector, length, 256));
        vm.prank(admin);
        reg.reassignCustody(id, custodianB, reason);

        bool ok = length > 0 && length <= 256;
        assertEq(reg.getEvidence(id).holder, ok ? custodianB : investigator);
        assertEq(_custody(custodianB), ok ? 1 : 0);
    }
}
