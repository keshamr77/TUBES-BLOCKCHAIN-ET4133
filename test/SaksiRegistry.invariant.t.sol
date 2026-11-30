// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {Test} from "forge-std/Test.sol";
import {SaksiRegistry} from "../src/SaksiRegistry.sol";

/// @notice Menjalankan aksi acak terhadap SaksiRegistry atas nama beberapa aktor
///         dan menyimpan "ghost state" untuk diperiksa oleh uji invariant.
contract SaksiHandler is Test {
    SaksiRegistry public reg;
    address public admin;
    address[] public actors;
    /// Peran instansi setiap aktor (bytes32(0) untuk aktor tanpa peran).
    bytes32[] public actorRoles;
    bytes32[2] public cases = [keccak256("LP/INV/2026"), keccak256("LP/INV2/2026")];

    uint256 public ghostRegistered;
    mapping(uint256 id => bytes32) public ghostHash;
    mapping(uint256 id => uint256) public ghostHistoryLength;
    mapping(uint256 id => bool) public ghostClosed;
    mapping(uint256 id => address) public ghostHolderAtClose;
    mapping(uint256 id => uint256) public ghostHistoryAtClose;
    mapping(uint256 id => uint256) public ghostDiscrepancies;

    bool public historyShrank;
    /// Diset jika ketidakcocokan hash pernah memindahkan pemegang atau tidak menambah counter.
    bool public discrepancyMovedCustody;

    uint256 internal nonce;

    constructor(SaksiRegistry reg_, address admin_, address[] memory actors_, bytes32[] memory roles_) {
        reg = reg_;
        admin = admin_;
        actors = actors_;
        actorRoles = roles_;
    }

    function actorCount() external view returns (uint256) {
        return actors.length;
    }

    /// @dev Dicatat setelah setiap aksi: riwayat tidak boleh pernah memendek.
    modifier tracksHistory(uint256 idSeed) {
        _;
        uint256 id = _existingId(idSeed);
        if (id <= reg.evidenceCount()) {
            uint256 len = reg.historyLength(id);
            if (len < ghostHistoryLength[id]) historyShrank = true;
            ghostHistoryLength[id] = len;
        }
    }

    function _actor(uint256 seed) internal view returns (address) {
        return actors[seed % actors.length];
    }

    function _case(uint256 seed) internal view returns (bytes32) {
        return cases[seed % cases.length];
    }

    function _existingId(uint256 seed) internal view returns (uint256) {
        uint256 count = reg.evidenceCount();
        return count == 0 ? 1 : (seed % count) + 1;
    }

    function register(uint256 actorSeed, uint256 caseSeed) external {
        address actor = _actor(actorSeed);
        bytes32 h = keccak256(abi.encode("berkas", nonce++));
        vm.prank(actor);
        try reg.registerEvidence(_case(caseSeed), keccak256("bukti uji"), h) returns (uint256 id) {
            ghostRegistered++;
            ghostHash[id] = h;
        } catch {}
    }

    function initiate(uint256 actorSeed, uint256 idSeed, uint256 toSeed) external tracksHistory(idSeed) {
        uint256 id = _existingId(idSeed);
        vm.prank(_actor(actorSeed));
        try reg.initiateTransfer(id, _actor(toSeed), "uji") {} catch {}
    }

    function accept(uint256 actorSeed, uint256 idSeed, bool useCorrectHash) external tracksHistory(idSeed) {
        uint256 id = _existingId(idSeed);
        bytes32 h = useCorrectHash ? ghostHash[id] : keccak256("salah");
        address holderBefore = id <= reg.evidenceCount() ? reg.getEvidence(id).holder : address(0);
        uint256 countBefore = id <= reg.evidenceCount() ? reg.getEvidence(id).discrepancyCount : 0;
        vm.prank(_actor(actorSeed));
        try reg.acceptTransfer(id, h) returns (bool accepted) {
            if (!accepted) {
                ghostDiscrepancies[id]++;
                SaksiRegistry.Evidence memory e = reg.getEvidence(id);
                if (e.holder != holderBefore || e.discrepancyCount != countBefore + 1) {
                    discrepancyMovedCustody = true;
                }
            }
        } catch {}
    }

    function reject(uint256 actorSeed, uint256 idSeed) external tracksHistory(idSeed) {
        uint256 id = _existingId(idSeed);
        vm.prank(_actor(actorSeed));
        try reg.rejectTransfer(id, "tolak") {} catch {}
    }

    function cancel(uint256 actorSeed, uint256 idSeed) external tracksHistory(idSeed) {
        uint256 id = _existingId(idSeed);
        vm.prank(_actor(actorSeed));
        try reg.cancelTransfer(id) {} catch {}
    }

    function close(uint256 actorSeed, uint256 idSeed) external tracksHistory(idSeed) {
        uint256 id = _existingId(idSeed);
        vm.prank(_actor(actorSeed));
        try reg.closeEvidence(id, "selesai") {
            ghostClosed[id] = true;
            ghostHolderAtClose[id] = reg.getEvidence(id).holder;
            ghostHistoryAtClose[id] = reg.historyLength(id);
        } catch {}
    }

    /// Penugasan oleh Admin (byAdmin) atau oleh aktor acak (biasanya ditolak kecuali Penyidik anggota).
    function assign(uint256 callerSeed, uint256 caseSeed, uint256 accountSeed, bool byAdmin) external {
        vm.prank(byAdmin ? admin : _actor(callerSeed));
        try reg.assignToCase(_case(caseSeed), _actor(accountSeed)) {} catch {}
    }

    function unassign(uint256 caseSeed, uint256 accountSeed) external {
        vm.prank(admin);
        try reg.unassignFromCase(_case(caseSeed), _actor(accountSeed)) {} catch {}
    }

    function reassign(uint256 idSeed, uint256 toSeed) external tracksHistory(idSeed) {
        uint256 id = _existingId(idSeed);
        vm.prank(admin);
        try reg.reassignCustody(id, _actor(toSeed), "pemulihan") {} catch {}
    }

    /// Mencabut atau memberikan kembali peran instansi aktor (mensimulasikan mutasi).
    function toggleRole(uint256 actorSeed) external {
        uint256 i = actorSeed % actors.length;
        bytes32 role = actorRoles[i];
        if (role == bytes32(0)) return;
        vm.startPrank(admin);
        if (reg.hasRole(role, actors[i])) reg.revokeRole(role, actors[i]);
        else reg.grantRole(role, actors[i]);
        vm.stopPrank();
    }
}

/// @notice Uji invariant SaksiRegistry.
contract SaksiRegistryInvariantTest is Test {
    SaksiRegistry internal reg;
    SaksiHandler internal handler;

    function setUp() public {
        address admin = makeAddr("admin");
        address[] memory actors = new address[](7);
        actors[0] = makeAddr("investigator1");
        actors[1] = makeAddr("investigator2");
        actors[2] = makeAddr("custodianA");
        actors[3] = makeAddr("custodianB");
        actors[4] = makeAddr("prosecutor");
        actors[5] = makeAddr("court");
        actors[6] = makeAddr("outsider");

        reg = new SaksiRegistry(admin);
        bytes32[] memory roles = new bytes32[](7);
        roles[0] = reg.INVESTIGATOR_ROLE();
        roles[1] = reg.INVESTIGATOR_ROLE();
        roles[2] = reg.CUSTODIAN_ROLE();
        roles[3] = reg.FORENSIC_ROLE();
        roles[4] = reg.PROSECUTOR_ROLE();
        roles[5] = reg.COURT_ROLE();
        vm.startPrank(admin);
        for (uint256 i; i < 6; i++) {
            reg.grantRole(roles[i], actors[i]);
        }
        vm.stopPrank();

        handler = new SaksiHandler(reg, admin, actors, roles);
        targetContract(address(handler));
        bytes4[] memory selectors = new bytes4[](10);
        selectors[0] = SaksiHandler.register.selector;
        selectors[1] = SaksiHandler.initiate.selector;
        selectors[2] = SaksiHandler.accept.selector;
        selectors[3] = SaksiHandler.reject.selector;
        selectors[4] = SaksiHandler.cancel.selector;
        selectors[5] = SaksiHandler.close.selector;
        selectors[6] = SaksiHandler.assign.selector;
        selectors[7] = SaksiHandler.unassign.selector;
        selectors[8] = SaksiHandler.reassign.selector;
        selectors[9] = SaksiHandler.toggleRole.selector;
        targetSelector(FuzzSelector({addr: address(handler), selectors: selectors}));
    }

    /// discrepancyCount sama dengan jumlah record DiscrepancyRecorded di riwayat
    /// dan jumlah ketidakcocokan yang diamati handler; ketidakcocokan tidak memindahkan bukti.
    function invariant_DiscrepancyCountMatchesHistory() public view {
        assertFalse(handler.discrepancyMovedCustody());
        for (uint256 id = 1; id <= reg.evidenceCount(); id++) {
            SaksiRegistry.CustodyRecord[] memory h = reg.getHistory(id);
            uint256 recorded;
            for (uint256 i; i < h.length; i++) {
                if (h[i].action == SaksiRegistry.Action.DiscrepancyRecorded) recorded++;
            }
            uint256 count = reg.getEvidence(id).discrepancyCount;
            assertEq(count, recorded);
            assertEq(count, handler.ghostDiscrepancies(id));
        }
    }

    /// Jumlah bukti sama dengan jumlah pendaftaran yang berhasil.
    function invariant_CountMatchesRegistrations() public view {
        assertEq(reg.evidenceCount(), handler.ghostRegistered());
    }

    /// Hash bukti tidak pernah berubah dan pemegang selalu terisi.
    function invariant_HashImmutableAndHolderSet() public view {
        for (uint256 id = 1; id <= reg.evidenceCount(); id++) {
            SaksiRegistry.Evidence memory e = reg.getEvidence(id);
            assertEq(e.fileHash, handler.ghostHash(id));
            assertEq(reg.evidenceIdByHash(e.fileHash), id);
            assertTrue(e.holder != address(0));
        }
    }

    /// Status InTransfer jika dan hanya jika ada calon penerima, dan penerima bukan pemegang.
    function invariant_PendingRecipientConsistent() public view {
        for (uint256 id = 1; id <= reg.evidenceCount(); id++) {
            SaksiRegistry.Evidence memory e = reg.getEvidence(id);
            bool inTransfer = e.status == SaksiRegistry.Status.InTransfer;
            assertEq(inTransfer, e.pendingRecipient != address(0));
            if (inTransfer) assertTrue(e.pendingRecipient != e.holder);
        }
    }

    /// Riwayat hanya bertambah; bukti Closed tidak pernah berubah lagi.
    function invariant_HistoryAppendOnlyAndClosedIsFinal() public view {
        assertFalse(handler.historyShrank());
        for (uint256 id = 1; id <= reg.evidenceCount(); id++) {
            uint256 len = reg.historyLength(id);
            assertGe(len, handler.ghostHistoryLength(id));
            assertGe(len, 1);

            if (handler.ghostClosed(id)) {
                SaksiRegistry.Evidence memory e = reg.getEvidence(id);
                assertEq(uint8(e.status), uint8(SaksiRegistry.Status.Closed));
                assertEq(e.holder, handler.ghostHolderAtClose(id));
                assertEq(len, handler.ghostHistoryAtClose(id));
            }
        }
    }

    /// Pemegang setiap bukti yang belum Closed selalu anggota perkaranya, begitu juga
    /// calon penerima (jika ada).
    function invariant_CustodyStaysWithinCaseMembers() public view {
        for (uint256 id = 1; id <= reg.evidenceCount(); id++) {
            SaksiRegistry.Evidence memory e = reg.getEvidence(id);
            if (e.status == SaksiRegistry.Status.Closed) continue;
            assertTrue(reg.isCaseMember(e.caseRef, e.holder));
            if (e.pendingRecipient != address(0)) assertTrue(reg.isCaseMember(e.caseRef, e.pendingRecipient));
        }
    }

    /// activeCustodyCount dan caseMemberCount sama dengan hitungan ulang dari data bukti dan anggota.
    function invariant_CaseCountersMatchState() public view {
        uint256 n = handler.actorCount();
        for (uint256 c; c < 2; c++) {
            bytes32 caseRef = handler.cases(c);
            uint256 members;
            for (uint256 a; a < n; a++) {
                address account = handler.actors(a);
                if (reg.isCaseMember(caseRef, account)) members++;
                uint256 expected;
                for (uint256 id = 1; id <= reg.evidenceCount(); id++) {
                    SaksiRegistry.Evidence memory e = reg.getEvidence(id);
                    if (e.caseRef != caseRef || e.status == SaksiRegistry.Status.Closed) continue;
                    if (e.holder == account) expected++;
                    if (e.pendingRecipient == account) expected++;
                }
                assertEq(reg.activeCustodyCount(caseRef, account), expected);
            }
            assertEq(reg.caseMemberCount(caseRef), members);
        }
    }
}
