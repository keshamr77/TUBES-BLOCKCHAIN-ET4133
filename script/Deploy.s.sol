// SPDX-License-Identifier: MIT
pragma solidity 0.8.28;

import {Script, console} from "forge-std/Script.sol";
import {SaksiRegistry} from "../src/SaksiRegistry.sol";

/// @notice Deploy SaksiRegistry dan siapkan peran untuk simulasi.
/// @dev Variabel lingkungan:
///      ADMIN_PRIVATE_KEY  kunci admin (deployer)
///      INVESTIGATOR       alamat penyidik                     -> INVESTIGATOR_ROLE
///      CUSTODIAN_A        alamat Gudang Bukti (Kustodian A)    -> CUSTODIAN_ROLE
///      CUSTODIAN_B        alamat Lab Forensik (Kustodian B)    -> FORENSIC_ROLE
///      PROSECUTOR         alamat Jaksa                         -> PROSECUTOR_ROLE
///      COURT              alamat Pengadilan                    -> COURT_ROLE
///      OUTSIDER           (opsional) akun uji tanpa peran; hanya diberi saldo
///      FUND_WEI           (opsional) isi saldo akun yang saldonya di bawah nilai ini
///      Penugasan perkara tidak dilakukan di sini: pendaftar pertama sebuah perkara otomatis
///      menjadi anggotanya, lalu menambahkan pihak lain lewat assignToCase.
contract Deploy is Script {
    function run() external returns (SaksiRegistry reg) {
        uint256 adminKey = vm.envUint("ADMIN_PRIVATE_KEY");
        address admin = vm.addr(adminKey);
        address investigator = vm.envAddress("INVESTIGATOR");
        address custodianA = vm.envAddress("CUSTODIAN_A");
        address custodianB = vm.envAddress("CUSTODIAN_B");
        address prosecutor = vm.envAddress("PROSECUTOR");
        address court = vm.envAddress("COURT");
        address outsider = vm.envOr("OUTSIDER", address(0));
        uint256 fundWei = vm.envOr("FUND_WEI", uint256(0));

        vm.startBroadcast(adminKey);
        reg = new SaksiRegistry(admin);
        reg.grantRole(reg.INVESTIGATOR_ROLE(), investigator);
        reg.grantRole(reg.CUSTODIAN_ROLE(), custodianA);
        reg.grantRole(reg.FORENSIC_ROLE(), custodianB);
        reg.grantRole(reg.PROSECUTOR_ROLE(), prosecutor);
        reg.grantRole(reg.COURT_ROLE(), court);

        if (fundWei > 0) {
            address[6] memory accounts = [investigator, custodianA, custodianB, prosecutor, court, outsider];
            for (uint256 i; i < accounts.length; i++) {
                if (accounts[i] != address(0) && accounts[i].balance < fundWei) {
                    (bool ok,) = payable(accounts[i]).call{value: fundWei}("");
                    require(ok, "funding failed");
                }
            }
        }
        vm.stopBroadcast();

        console.log("SaksiRegistry:", address(reg));
        console.log("Admin:", admin);
    }
}
