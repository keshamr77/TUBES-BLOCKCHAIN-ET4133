#!/usr/bin/env bash
# Aksi Admin SaksiRegistry lewat `cast send`, untuk deployment mode publik
# (config.js tanpa kunci Admin, panel Admin di frontend nonaktif).
#
# Kunci Admin dibaca dari env ADMIN_PRIVATE_KEY dan tidak pernah ditulis ke berkas.
# Alamat kontrak dan RPC diambil dari env CONTRACT dan RPC_URL, atau dari frontend/config.js.
#
# Pemakaian:
#   scripts/admin.sh status
#   scripts/admin.sh pause | unpause
#   scripts/admin.sh grant  <peran> <alamat>
#   scripts/admin.sh revoke <peran> <alamat>
#   scripts/admin.sh roles  <alamat>
#   scripts/admin.sh assign   "<nomor perkara>" <alamat>
#   scripts/admin.sh unassign "<nomor perkara>" <alamat>
#   scripts/admin.sh member   "<nomor perkara>" <alamat>
#   scripts/admin.sh reassign <id bukti> <alamat tujuan> "<alasan>"
#
# <peran>: penyidik | gudang | lab | jaksa | pengadilan | admin
#          (alias: investigator, custodian, forensic, prosecutor, court)
set -euo pipefail
cd "$(dirname "$0")/.."
export PATH="$HOME/.foundry/bin:$PATH"

CONFIG=frontend/config.js
from_config() { [ -f "$CONFIG" ] && sed -n "s/^ *$1: \"\([^\"]*\)\".*/\1/p" "$CONFIG" | head -1 || true; }
CONTRACT="${CONTRACT:-$(from_config contractAddress)}"
RPC_URL="${RPC_URL:-$(from_config rpcUrl)}"
RPC_URL="${RPC_URL:-http://127.0.0.1:8545}"

die() { echo "Galat: $*" >&2; exit 1; }
usage() { sed -n '2,20p' "$0" | sed 's/^# \{0,1\}//'; exit 1; }

[ -n "$CONTRACT" ] || die "alamat kontrak tidak diketahui. Set env CONTRACT=0x... atau jalankan scripts/deploy.sh dulu."

role_hash() {
  case "${1,,}" in
    penyidik|investigator) cast keccak "INVESTIGATOR_ROLE" ;;
    gudang|custodian) cast keccak "CUSTODIAN_ROLE" ;;
    lab|forensic|forensik) cast keccak "FORENSIC_ROLE" ;;
    jaksa|prosecutor) cast keccak "PROSECUTOR_ROLE" ;;
    pengadilan|court) cast keccak "COURT_ROLE" ;;
    admin) echo 0x0000000000000000000000000000000000000000000000000000000000000000 ;;
    *) die "peran '$1' tidak dikenal (penyidik|gudang|lab|jaksa|pengadilan|admin)" ;;
  esac
}

# Sama dengan frontend: trim + huruf besar, lalu keccak256 atas byte UTF-8.
case_ref() {
  local n
  n=$(printf '%s' "$1" | sed 's/^[[:space:]]*//; s/[[:space:]]*$//')
  [ -n "$n" ] || die "nomor perkara kosong"
  n="${n^^}"
  cast keccak "$(cast from-utf8 "$n")"
}

check_addr() { [[ "$1" =~ ^0x[0-9a-fA-F]{40}$ ]] || die "alamat tidak valid: $1"; }

send() {
  [ -n "${ADMIN_PRIVATE_KEY:-}" ] || die "set env ADMIN_PRIVATE_KEY terlebih dahulu (kunci tidak disimpan di berkas mana pun)."
  echo "> $*"
  local out msg
  if ! out=$(cast send --rpc-url "$RPC_URL" --private-key "$ADMIN_PRIVATE_KEY" "$CONTRACT" "$@" --json 2>&1); then
    # cast sudah menerjemahkan custom error kontrak (misalnya NotCaseMember(...)) di pesannya.
    msg=$(jq -r '.errors[0].message // empty' <<<"$out" 2>/dev/null || true)
    echo "DITOLAK: ${msg:-$out}" >&2
    exit 1
  fi
  local status block hash
  status=$(jq -r '.status' <<<"$out")
  block=$(jq -r '.blockNumber' <<<"$out")
  hash=$(jq -r '.transactionHash' <<<"$out")
  echo "status: $([ "$status" = 0x1 ] && echo berhasil || echo GAGAL)  blok: $((block))  tx: $hash"
}

call() { cast call --rpc-url "$RPC_URL" "$CONTRACT" "$@"; }

CMD="${1:-}"; shift || true
case "$CMD" in
  status)
    echo "Kontrak : $CONTRACT"
    echo "RPC     : $RPC_URL"
    echo "Dijeda  : $(call 'paused()(bool)')"
    echo "Bukti   : $(call 'evidenceCount()(uint256)')"
    ;;
  pause) send 'pause()' ;;
  unpause) send 'unpause()' ;;
  grant|revoke)
    [ $# -eq 2 ] || usage
    check_addr "$2"
    send "${CMD}Role(bytes32,address)" "$(role_hash "$1")" "$2"
    ;;
  roles)
    [ $# -eq 1 ] || usage
    check_addr "$1"
    for r in penyidik gudang lab jaksa pengadilan admin; do
      printf '%-11s %s\n' "$r" "$(call 'hasRole(bytes32,address)(bool)' "$(role_hash "$r")" "$1")"
    done
    ;;
  assign|unassign)
    [ $# -eq 2 ] || usage
    check_addr "$2"
    ref=$(case_ref "$1")
    echo "caseRef : $ref"
    if [ "$CMD" = assign ]; then send 'assignToCase(bytes32,address)' "$ref" "$2"
    else send 'unassignFromCase(bytes32,address)' "$ref" "$2"; fi
    ;;
  member)
    [ $# -eq 2 ] || usage
    check_addr "$2"
    ref=$(case_ref "$1")
    echo "caseRef         : $ref"
    echo "anggota         : $(call 'isCaseMember(bytes32,address)(bool)' "$ref" "$2")"
    echo "jumlah anggota  : $(call 'caseMemberCount(bytes32)(uint256)' "$ref")"
    echo "kustodi aktif   : $(call 'activeCustodyCount(bytes32,address)(uint256)' "$ref" "$2")"
    ;;
  reassign)
    [ $# -eq 3 ] || usage
    [[ "$1" =~ ^[0-9]+$ ]] || die "id bukti harus angka: $1"
    check_addr "$2"
    [ -n "$3" ] || die "alasan wajib diisi"
    send 'reassignCustody(uint256,address,string)' "$1" "$2" "$3"
    ;;
  *) usage ;;
esac
