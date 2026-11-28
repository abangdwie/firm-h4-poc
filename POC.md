# PoC H4 — Fully-repaid borrower permanently blocked on 3 FiRM markets

> **Status: KLAIM TERBUKTI.** Fork test lokal, 4/4 test hijau.
> **Perkiraan severity: Low ($300 bila diterima).** Bukan submit — submit butuh perintah Ndan.
> **Tanggal:** 29 Nov 2026 ~00:10 WIB. **Penulis:** Calm (subagent PoC).
> **Lanjutan dari:** [TRIAGE.md](../TRIAGE.md) (hipotesis H4) dan [VERIFY.md](../VERIFY.md) (verifikasi live).

---

## 1. Ringkasan eksekutif

Seorang user yang **melunasi utang DOLA-nya sampai nol** di market sFRAX (dan dua market lain yang
pakai BorrowController yang sama) **tidak bisa meminjam lagi — selamanya** — selama BorrowController
tersebut bukan DBR minter. Pinjaman kedua revert dengan pesan persis
`"Denied by borrow controller"`. Tidak ada jalan pemulihan mandiri: `accrueDueTokens()` dan
`repay(0)` sama-sama no-op dalam state ini. Blokir terbukti masih berlaku setelah +365 hari.

Kontrol membuktikan penyebabnya adalah status minter, bukan mekanisme umum: skenario yang sama di
market CRV — yang BorrowController-nya **adalah** DBR minter — berhasil, dan BorrowController
mencetak kompensasi deficit DBR ke borrower (0,00951 DBR untuk jeda 60 detik).

**Dua kualifikasi penting (jujur):**

1. **Dampak live saat ini NOL.** Ketiga market yang terdampak (`sFRAX`, `crvUSD-DOLA-Convex`,
   `crvUSD-DOLA-Yearn`) berstatus `borrowPaused = true` di mainnet, dan sFRAX/Yearn memegang 0 DOLA.
   Temuan ini menjadi berdampak hanya bila market di-unpause di masa depan.
2. **Dana user TIDAK terkunci.** Korban masih bisa menarik seluruh collateral-nya (dibuktikan di
   test, langkah 8). Yang hilang hanya kemampuan meminjam lagi di market itu. Governance juga bisa
   memulihkan dengan `DBR.addMinter(BorrowController)` — satu panggilan operator.

Karena itu penilaian jujur adalah **Low**, bukan Medium.

---

## 2. Prasyarat & cara menjalankan ulang

| Item | Nilai |
| --- | --- |
| Tool | Foundry 1.9.0 (`forge`/`cast`, via `foundryup`) |
| Solc / EVM | 0.8.20 / cancun (sesuai `foundry.toml` repo firm) |
| Fork | Ethereum mainnet, block **26514979**, ts **1795883903** (Sabtu 28 Nov 2026 16:38:23 UTC / 23:38:23 WIB) |
| RPC fork | `https://eth.drpc.org` (bekerja). Cadangan: `https://ethereum.publicnode.com` (403 intermiten untuk archive request pada 28 Nov ~23:53 WIB), `https://eth.llamarpc.com` (down, Cloudflare 525 pada 28 Nov ~23:59 WIB) |
| Snapshot kode (penjelasan mekanisme saja) | `InverseFinance/firm` @ `6cd9f06` (13 Nov 2024), di `../firm/` (read-only, tidak diubah) |
| Direktori PoC | `~/workspace/bug-bounty/mantis-firm-recon/poc-h4/` |

```bash
export PATH="$PATH:$HOME/.foundry/bin"
export TMPDIR=$HOME/tmp          # /tmp VM hanya 512M tmpfs
cd ~/workspace/bug-bounty/mantis-firm-recon/poc-h4
forge test -vv                   # 4 test, ~2 detik
forge test --match-test test_H4_sfraxVictimBlockedForever -vvvv   # trace lengkap
```

Catatan: `firm/lib/forge-std` di clone ternyata **kosong** (submodule tidak ter-checkout), jadi
`forge-std` dipasang segar ke `poc-h4/lib/` via `forge install foundry-rs/forge-std --no-git`.
Clone `firm/` tidak diubah sama sekali.

Perintah di atas **hanya fork lokal**. Tidak ada transaksi mainnet, dana asli, wallet, atau key.

---

## 3. State live yang diverifikasi (fork block 26514979)

Semua nilai di bawah dibaca dari mainnet dan ditegaskan ulang oleh `test_H4_liveConfig`:

| Item | sFRAX market | CRV market (kontrol) |
| --- | --- | --- |
| Market | `0xFEA3A862eE4b3F9b6015581d6d2D25AF816C54f1` | `0x63fAd99705a255fE2D500e498dbb3A9aE5AA1Ee8` |
| Collateral | sFRAX `0xA663B02CF0a4b149d2aD41910CB81e23e1c41c32` (CF 9000) | CRV `0xD533a949740bb3306d119CC777fa900bA034cd52` (CF 6300) |
| BorrowController | `0xEEBea1ed06EeB120CbF72Fad195683746b5A5245` | `0x01ECA33e20a4c379Bd8A5361f896A7dd2bAE4ce8` |
| `DBR.minters(BC)` | **false** | **true** |
| `borrowPaused()` | **true** | false |
| Saldo DOLA market | **0** | 500.000 DOLA |
| `minDebts` | 3.000 DOLA | 3.000 DOLA |
| `dailyLimits` | 2.000.000 DOLA | 500.000 DOLA |
| `isPriceStale` | false | false |

Kontrak pendukung: DBR `0xAD038Eb671c44b853887A7E32528FaB35dC5D710`,
DOLA `0x865377367054516e17014CcdED1e7d814EDC9ce4`,
Oracle `0xaBe146CF570FD27ddD985895ce9B138a7110cce8`.

Catatan kecil: VERIFY.md mencatat ts blok 26514979 = 1795883387, sedangkan pembacaan langsung
Foundry/cast dari `eth.drpc.org` adalah **1795883903** (selisih 516 detik). Angka yang dipakai PoC
adalah pembacaan langsung; selisih ini tidak memengaruhi mekanisme.

---

## 4. Modifikasi fork yang dilakukan (diungkapkan penuh)

Karena ketiga market terdampak sedang **paused** dan sFRAX memegang **0 DOLA**, perjalanan user
tidak bisa direproduksi di fork tanpa dua langkah setup — keduanya adalah **state operasional,
bukan bagian dari mekanisme kerentanan**:

1. **Unpause market sFRAX via prank governance**
   (`vm.prank(0x926dF14a23BE491164dCF93f4c468A50ef659D5B)` → `pauseBorrows(false)`).
   Hanya gov / pauseGuardian yang bisa melakukan ini di mainnet.
2. **Danai market sFRAX dengan 500.000 DOLA** (`deal(DOLA, sFRAX_MKT, 500_000 ether)`).

Tanpa kedua langkah ini, pinjaman pertama pun tidak bisa terjadi — yang justru menegaskan
kualifikasi #1 di atas: dampak live saat ini nol sampai market di-unpause dan didanai.

---

## 5. Hasil test

`forge test -vv` — **4 passed, 0 failed** (log lengkap: [`forge-test.log`](forge-test.log);
trace victim: [`forge-trace-victim.log`](forge-trace-victim.log)).

### 5.1 Skenario utama — sFRAX, korban terblokir selamanya ✅

`test_H4_sfraxVictimBlockedForever` — user `0xBEEF`, pinjam **5.000 DOLA** (di atas minDebt 3.000)
dengan jaminan **100.000 sFRAX**:

| Langkah | Hasil |
| --- | --- |
| 1. Pinjam pertama | **OK.** `Market.debts == 5.000 DOLA`, `DBR.debts == 5.000 DOLA`, saldo DOLA user 5.000 |
| 2. +30 menit, lunas total (`repay(user, type(uint).max)`) | **OK.** Utang market 0, utang DBR 0, `lastUpdated = 1795885703`, `dueTokensAccrued = 0,285388127853881278 DBR` |
| 3. +1 menit (supaya `lastUpdated != block.timestamp`) | — |
| 4. Upaya pemulihan mandiri | `accrueDueTokens(user)` → `lastUpdated` **tidak berubah**. `repay(user, 0)` → `lastUpdated` **tidak berubah**. Utang tetap 0. **Tidak ada jalan pemulihan mandiri.** |
| 5. `borrowAllowed(user, user, 5000 DOLA)` dipanggil persis seperti market memanggilnya (prank sebagai market) | **`false`**. Harga terbukti **fresh** (`isPriceStale == false`), jadi `false` ini hanya bisa berasal dari blok edge-case. |
| 6. Pinjam kedua | **REVERT: `Denied by borrow controller`** |
| 7. +365 hari, cek lagi | `borrowAllowed` masih **`false`** — permanen selama BC bukan minter |
| 8. Tarik collateral | **OK.** 100.000 sFRAX kembali utuh — **dana tidak terkunci** |

### 5.2 Kontrol — CRV, pinjaman kedua berhasil ✅

`test_H4_crvControlBorrowsAgain` — skenario identik di market CRV (BC 0x01ec…, minter):

| Langkah | Hasil |
| --- | --- |
| 1. Pinjam pertama 5.000 DOLA (jaminan 100.000 CRV) | OK |
| 2. +30 menit, lunas total | OK, utang 0, `lastUpdated > 0` |
| 3. +1 menit | — |
| 4. `borrowAllowed` | **`true`**. BC mencetak kompensasi deficit DBR ke borrower: **0,009512937595129375 DBR** (= 60 dtk × 5.000 / 365 hari — persis rumus di kode) |
| 5. Pinjam kedua | **BERHASIL.** `Market.debts == 5.000 DOLA`, `DBR.debts == 5.000 DOLA` |

Satu-satunya perbedaan antara kedua skenario adalah status minter BorrowController. Ini
membuktikan perbedaan perilaku memang karena mitigasi minter.

### 5.3 Varian perjalanan realistis — pinjaman 30 hari (korban) ✅

`test_H4_longLoanVictimStillBlocked` — pinjaman 5.000 DOLA, +30 hari, lunas total, +1 hari,
pinjam lagi:

- `dueTokensAccrued` setelah lunas = **410,958904109589041095 DBR** (= 30 × 5.000 / 365 — persis).
- Pinjaman kedua **revert `Denied by borrow controller`**.
- **Artefak fork yang diukur & diungkapkan:** setelah warp +31 hari, `isPriceStale(sFRAX) == true`
  karena feed Chainlink beku di blok fork (bukan karena feed live bermasalah). Atribusi ke
  edge-case tetap sah karena (a) blok edge-case di `borrowAllowed` berjalan **sebelum** cek
  staleness dalam urutan kode, dan (b) test 5.1 membuktikan revert yang sama dengan harga yang
  terbukti fresh.

### 5.4 Artefak fork: kenapa bukti utama memakai pinjaman pendek

Feed Chainlink beku di blok fork. Kesegaran feed yang diukur di blok 26514979:

| Feed | `updatedAt` | Umur di fork | Threshold | Headroom |
| --- | --- | --- | --- | --- |
| sFRAX `0x90787a14B3D30E4865C9cF7b61B6FC04533A5F48` | 1795883255 | 648 dtk | 3.660 dtk | 3.012 dtk |
| CRV `0xCd627aA160A6fA45Eb793D19Ef54f5062F20f33f` | 1795871535 | 12.368 dtk | 86.460 dtk | 74.092 dtk |

Bukti utama (5.1 & 5.2) memakai total elapsed **31 menit** (30 menit + 1 menit) — di dalam headroom
sFRAX (umur feed saat pinjam kedua = 648 + 1.860 = 2.508 dtk < 3.660 dtk) — dan menegaskan
`isPriceStale == false` tepat sebelum pinjaman kedua. Dengan begitu staleness tersingkir sebagai
penjelasan alternatif. Di mainnet live, feed terus update, jadi staleness bukan faktor di sini.

---

## 6. Bukti (trace)

Kutipan dari [`forge-trace-victim.log`](forge-trace-victim.log) — panggilan pinjaman kedua:

```
sFRAX market::borrow(5000000000000000000000 [5e21])
├─ BC 0xeebe (non-minter)::borrowAllowed(victim, victim, 5000e18)
│  ├─ DBR::lastUpdated(victim)  → 1795885703
│  ├─ DBR::debts(victim)        → 0
│  ├─ DBR::markets(sFRAX)       → true
│  ├─ DBR::minters(BC 0xeebe)   → false
│  └─ ← [Return] false
└─ ← [Revert] Denied by borrow controller
```

Pesan revert persis: **`Denied by borrow controller`** (dari `Market.borrowInternal`,
`Market.sol:400`).

---

## 7. Akar masalah (kode)

Snapshot `firm/src/` (dipakai untuk penjelasan; perilaku dibuktikan terhadap **bytecode live**
via fork — lihat §9):

**`BorrowController.borrowAllowed` (`BorrowController.sol:100-125`)** — urutan cek:

1. Daily limit.
2. **Blok edge-case (baris 108–116):** bila `lastUpdated > 0 && debts == 0 &&
   lastUpdated != block.timestamp`, hitung `deficit = (now - lastUpdated) * amount / 365 days`;
   bila `!DBR.minters(address(this))` → **`return false`**; bila minter → `DBR.mint(borrower, deficit)`.
3. `isBelowMinDebt` (baris 119).
4. `isPriceStale` (baris 121) — berjalan **setelah** blok edge-case.
5. Cek EOA / allowlist.

**`DBR.accrueDueTokens` (`DBR.sol:285-292`):** bila `accrued == 0` (utang 0) dan
`lastUpdated != 0`, `lastUpdated` **tidak** di-update — dan bila `lastUpdated == block.timestamp`
langsung return. Karena itu tidak ada panggilan publik yang bisa mereset `lastUpdated` untuk user
berutang nol. Satu-satunya pemulihan: meminjam di market lain yang BC-nya minter (yang akan
memanggil `accrueDueTokens` saat ada utang), atau governance menambahkan BC sebagai minter
(`DBR.addMinter`, `DBR.sol:82`, `onlyOperator`).

**`Market.borrowInternal` (`Market.sol:400,406`):** `require(borrowController.borrowAllowed(...),
"Denied by borrow controller")` berjalan **sebelum** `dbr.onBorrow(...)`.

Intinya: mitigasi edge-case (mint deficit sebagai kompensasi) hanya aktif di BC yang terdaftar
sebagai DBR minter. Tiga dari enam market memakai BC `0xeebe…` yang **bukan** minter — mitigasi
tidak aktif di sana, dan cabang `return false` mengubah kondisi edge-case yang seharusnya
sementara menjadi blokir permanen.

---

## 8. Penilaian severity — Low

| Dimensi | Penilaian |
| --- | --- |
| **Dampak** | Kehilangan permanen kemampuan meminjam di 3 market bagi user yang melunasi utang sampai nol. Bukan kehilangan dana: collateral tetap bisa ditarik (§5.1 langkah 8). Bukan risiko insolvensi protokol. |
| **Likelihood / pemicu** | Pelunasan penuh adalah peristiwa lifecycle normal, bukan serangan — setiap user yang melunasinya akan mengalaminya. Tapi **dampak live saat ini nol**: ketiga market paused + 2 dari 3 memegang 0 DOLA. |
| **Pemulihan** | Ada, tapi butuh governance (`DBR.addMinter`). Tidak ada pemulihan mandiri. |
| **Kenapa bukan Medium** | Tidak ada dana yang hilang atau berisiko; tidak ada vektor griefing oleh penyerang (korban "menyerang" dirinya sendiri dengan melunasi); pemulihan via governance itu sepele; dan exploitability live saat ini tertutup oleh pause. |
| **Kenapa bukan Informational** | Ini kehilangan fungsionalitas permanen yang nyata bagi user yang terdampak, akibat rollout mitigasi yang tidak lengkap (3 dari 6 market tidak terlindungi), tanpa jalan keluar mandiri. Cocok dengan tier Low Inverse ($300). |
| **Risiko duplikat** | Rendah. VERIFY.md: laporan C4 2022 yang di-judge + 125 file QA sudah di-grep penuh — tidak ada temuan yang cocok. Mitigasi edge-case ini sendiri tampaknya ditambahkan setelah C4 (komentar "prevent effects of edge case bug"); temuannya adalah mitigasi itu tidak diterapkan ke semua BC. |

**Rekomendasi mitigasi (untuk draf laporan):** daftarkan BorrowController `0xeebe…` sebagai DBR
minter via `DBR.addMinter(0xEEBea1ed06EeB120CbF72Fad195683746b5A5245)` — atau, bila tim sengaja
tidak menjadikannya minter, tambahkan jalur pemulihan mandiri (mis. izinkan `accrueDueTokens`
mereset `lastUpdated` saat utang 0, atau izinkan pinjaman pertama pasca-pelunasan melewati blok
edge-case satu kali). Perlu dicatat: menjadikan BC sebagai minter juga memberinya kemampuan
mencetak DBR kompensasi — tim harus menimbang itu, tapi itulah tepatnya yang sudah dilakukan BC
`0x01ec…` di tiga market lain.

---

## 9. Batasan & hal yang TIDAK dibuktikan PoC ini

- **Bytecode live vs snapshot tidak di-diff.** Perilaku dibuktikan terhadap bytecode yang
  di-deploy di mainnet (fork), jadi bukti perilaku tidak bergantung pada snapshot. Namun nomor
  baris dan kutipan kode di §7 merujuk pada snapshot `6cd9f06`; bila bytecode live berbeda dari
  snapshot, penjelasan barisnya bisa meleset sementara perilakunya tetap.
- **Market yang lebih baru tidak dienumerasi.** Enam market berasal dari `ConfigAddr.sol`
  (Nov 2024). Bila ada market baru dengan BC non-minter lain, cakupannya bisa lebih luas — tidak
  dicek di PoC ini.
- **Tidak ada pengujian terhadap `depositAndBorrow`, `borrowOnBehalf`, atau `repayAndWithdraw`.**
  Jalur-jalur itu memakai `borrowInternal` yang sama, jadi hasil yang sama diharapkan, tapi tidak
  diuji.
- **RPC publik tidak stabil selama pengerjaan** (publicnode 403 intermiten, llamarp 525 down).
  Fork akhirnya berjalan di `eth.drpc.org`. Bila RPC gagal saat reproduksi, coba RPC lain atau
  lain waktu — jangan anggap gagal reproduksi sebagai bukti tidak ada.
- **Tidak ada pengujian skenario "korban meminjam di market minter lalu kembali".** VERIFY.md
  mencatat itu sebagai jalan keluar teoritis (meminjam di market minter akan memanggil
  `accrueDueTokens` saat ada utang dan mereset `lastUpdated`); tidak diuji di PoC ini.

---

## 10. Draf struktur laporan Mantis (BUKAN submit)

> Submit adalah langkah terpisah — butuh perintah Ndan setelah membaca laporan ini.
> `submit_report` di MCP client tetap diblokir sampai ada persetujuan eksplisit per laporan.

**Judul:** Fully-repaid borrowers are permanently unable to borrow again on markets whose
BorrowController is not a DBR minter

**Severity:** Low

**Ringkasan:** `BorrowController.borrowAllowed()` menolak pinjaman dari user dengan
`DBR.debts == 0` dan `lastUpdated > 0` bila BorrowController bukan DBR minter — dan tidak ada
panggilan yang bisa mereset `lastUpdated` dalam state itu. Tiga market (sFRAX,
crvUSD-DOLA-Convex, crvUSD-DOLA-Yearn) memakai BorrowController `0xeebe…` yang bukan minter,
sementara tiga market lain memakai `0x01ec…` yang minter. User yang melunasi utangnya sampai nol
di tiga market pertama tidak bisa meminjam lagi selamanya (sampai governance bertindak).

**Dampak:** kehilangan permanen akses meminjam di market terdampak bagi user yang melunasi penuh;
dana tidak terkunci (collateral tetap bisa ditarik); pemulihan butuh governance
(`DBR.addMinter`). Dampak live saat ini dibatasi karena ketiga market sedang borrow-paused.

**Langkah reproduksi (fork mainnet, blok 26514979):**

1. Unpause market sFRAX via gov prank; danai market dengan 500.000 DOLA (setup fork saja —
   market live sedang paused & kosong).
2. User deposit 100.000 sFRAX, pinjam 5.000 DOLA.
3. Maju 30 menit, `repay(user, type(uint).max)` — utang 0, `lastUpdated > 0`.
4. Maju 1 menit. `accrueDueTokens(user)` dan `repay(user, 0)` tidak mengubah `lastUpdated`.
5. `borrowAllowed(user, user, 5000 DOLA)` → `false` (harga fresh — bukan staleness).
6. `borrow(5000 DOLA)` → revert `Denied by borrow controller`.
7. Kontrol: skenario sama di market CRV → `borrowAllowed` → `true` (+ mint kompensasi DBR
   0,00951 DBR), pinjaman kedua berhasil.

**PoC:** `test/H4PoC.t.sol` di direktori ini (Foundry, `forge test -vv`, 4/4 hijau) +
`forge-test.log` + `forge-trace-victim.log`.

**Referensi kode:** `BorrowController.sol:108-116` (blok edge-case, baris 114
`if(!DBR.minters(address(this))) return false;`), `Market.sol:400`, `DBR.sol:285-292`,
`DBR.sol:82` (`addMinter`).

**Mitigasi yang disarankan:** daftarkan `0xeebe…` sebagai DBR minter, atau tambahkan jalur
pemulihan mandiri untuk user berutang nol.

**Pengungkapan:** PoC memakai fork lokal dengan dua modifikasi setup (unpause + pendanaan market)
yang diungkapkan di §4; ketiga market terdampak sedang paused di mainnet sehingga dampak live
saat ini nol sampai di-unpause.

---

## 11. File di direktori ini

| File | Isi |
| --- | --- |
| `test/H4PoC.t.sol` | Kontrak test Foundry (4 test) |
| `foundry.toml` | Konfigurasi Foundry (solc 0.8.20, evm cancun, RPC endpoints) |
| `remappings.txt` | `forge-std` → `lib/forge-std/src/` |
| `lib/forge-std/` | forge-std (dipasang segar; `firm/lib` kosong) |
| `forge-test.log` | Output final `forge test -vv` (4 passed, 0 failed) |
| `forge-test-run1..4.log` | Log run perantara (run1: remapping salah; run2: checksum alamat; run3: kontrol gagal karena staleness — lihat §5.4; run4: 4/4 hijau sebelum langkah withdraw) |
| `forge-trace-victim.log` | Trace `-vvvv` skenario utama (bukti §6) |
| `POC.md` | Laporan ini |
