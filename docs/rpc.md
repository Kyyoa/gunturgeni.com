# RPC Functions — Guntur Geni Fitness Center

Daftar lengkap stored procedures (RPC) untuk operasional backend Supabase.

---

## 1. `create_member_with_membership`

**Tujuan:** Membuat member baru dan langsung mengaktifkan paket keanggotaan dalam satu transaksi atomik. Jika gagal di tengah, semua INSERT rollback — tidak ada data parsial.

**Endpoint:** `POST /rest/v1/rpc/create_member_with_membership`

### Parameter

| Nama | Tipe | Wajib | Default | Deskripsi |
|------|------|-------|---------|-----------|
| `p_full_name` | `text` | ✅ | — | Nama lengkap member |
| `p_email` | `text` | ✅ | — | Alamat email (harus unik) |
| `p_phone` | `text` | ❌ | `''` | Nomor telepon |
| `p_plan_id` | `uuid` | ❌ | `NULL` | ID paket dari tabel `membership_plans`. Jika `NULL`, member dibuat tanpa paket (status `active`, tanpa membership terikat) |

### Return

```json
{ "id": "uuid" }
```

`id` = UUID member yang baru dibuat.

### Flow

```
INSERT members (status='active')
  ↓ (jika p_plan_id IS NOT NULL)
SELECT plan FROM membership_plans BY p_plan_id
  ↓
INSERT member_memberships (starts_at=today, ends_at=today+duration_days, status='active')
  ↓
INSERT payments (amount=plan.price, method='tunai', status='paid', paid_at=now())
  ↓
UPDATE members SET membership_expires_at = ends_at
  ↓
RETURN { id }
```

Jika salah satu langkah gagal → seluruh transaksi ROLLBACK.

### Error

| HTTP | Kondisi |
|------|---------|
| 401 | `current_role()` bukan `admin` atau `kasir` |
| 404 | `p_plan_id` mengacu ke plan yang tidak ada |
| 409 | Duplikat `email` (constraint unique violasi) |

---

## 2. `renew_membership`

**Tujuan:** Memperpanjang membership member yang sudah ada. Membuat record membership + payment baru secara atomik. Otomatis menumpuk durasi jika masih ada sisa masa aktif.

**Endpoint:** `POST /rest/v1/rpc/renew_membership`

### Parameter

| Nama | Tipe | Wajib | Deskripsi |
|------|------|-------|-----------|
| `p_member_id` | `uuid` | ✅ | ID member yang akan diperpanjang |
| `p_plan_id` | `uuid` | ✅ | ID paket dari `membership_plans` |

### Return

```json
{ "id": "uuid", "ends_at": "2026-09-23" }
```

`id` = UUID membership baru, `ends_at` = tanggal berlaku membership setelah perpanjangan.

### Flow

```
VERIFY deleted_at IS NULL → RAISE jika sudah dihapus
  ↓
SELECT plan FROM membership_plans BY p_plan_id → RAISE jika tidak ditemukan
  ↓
Tentukan v_starts:
  - Jika ada membership aktif yang masih berjalan → v_starts = ends_at terakhir + 1 (stacking)
  - Jika tidak ada atau sudah expired → v_starts = hari ini
  ↓
v_ends = v_starts + plan.duration_days
  ↓
INSERT member_memberships (starts_at=v_starts, ends_at=v_ends, status='active')
  ↓
INSERT payments (amount=plan.price, method='tunai', status='paid', paid_at=now())
  ↓
UPDATE members SET status='active', membership_expires_at=v_ends
  ↓
RETURN { id, ends_at }
```

### Error

| HTTP | Kondisi |
|------|---------|
| 401 | `current_role()` bukan `admin` atau `kasir` |
| 400 | Member sudah di-soft-delete (`deleted_at IS NOT NULL`) |
| 404 | Plan dengan `p_plan_id` tidak ditemukan |

---

## 3. `soft_delete_member`

**Tujuan:** Menonaktifkan member dengan soft delete — record tetap di database dengan timestamp hapus. Histori pembayaran, membership, dan attendance tetap utuh (referenced by FK).

**Endpoint:** `POST /rest/v1/rpc/soft_delete_member`

### Parameter

| Nama | Tipe | Wajib | Deskripsi |
|------|------|-------|-----------|
| `p_member_id` | `uuid` | ✅ | ID member yang akan dihapus |

### Return

`HTTP 204 No Content` — sukses.

### Flow

```
VERIFY current_role() = 'admin' → RAISE jika bukan admin
  ↓
UPDATE members SET deleted_at=now(), deleted_by=auth.uid() WHERE id=p_member_id AND deleted_at IS NULL
  ↓
IF NOT FOUND → RAISE 'Member tidak ditemukan atau sudah dihapus'
  ↓
RETURN (void/204)
```

Tidak ada perubahan pada tabel `member_memberships`, `payments`, atau `attendances` — semua FK tetap mengarah ke record member yang di-soft-delete.

### Error

| HTTP | Kondisi |
|------|---------|
| 401 | `current_role()` bukan `admin` (`kasir` tidak bisa hapus) |
| 404 | Member tidak ditemukan atau sudah di-soft-delete sebelumnya |

---

---

## 4. `checkin_member`

**Tujuan:** Validasi dan mencatat presensi (check-in) member. Semua validasi dilakukan di backend — aman meskipun request dikirim langsung ke API.

**Endpoint:** `POST /rest/v1/rpc/checkin_member`

### Parameter

| Nama | Tipe | Wajib | Deskripsi |
|------|------|-------|-----------|
| `p_member_id` | `uuid` | ✅ | ID member yang akan check-in |

### Return

Sukses:
```json
{ "ok": true, "id": "uuid" }
```
Gagal:
```json
{ "ok": false, "error": "pesan error" }
```

### Validasi Backend (berurutan)

1. **Role** — `current_role()` harus `admin` atau `kasir`
2. **Member exists** — `SELECT id FROM members WHERE id = p_member_id`
3. **Not deleted** — `deleted_at IS NULL` (jika tidak NULL → tolak)
4. **No duplicate hari ini** — `SELECT FROM attendances WHERE member_id AND checkin_date = today`
5. **Membership aktif** — `SELECT FROM member_memberships WHERE status='active' AND ends_at >= today`
6. **INSERT attendance** — hanya jika semua validasi lolos

### Error Messages

| Response | Kondisi |
|----------|---------|
| `"Member tidak ditemukan atau telah dihapus"` | UUID tidak dikenal atau `deleted_at IS NOT NULL` |
| `"Member sudah melakukan check-in hari ini"` | Sudah ada attendance hari ini (cek `checkin_date`) |
| `"Membership sudah berakhir"` | Tidak ada membership aktif atau sudah expired |
| SQL Exception 401 | `current_role()` bukan `admin`/`kasir` |

### Database Safety

- `attendances_member_date_idx` — **unique index** pada `(member_id, checkin_date)` di level database.
- Jika ada race condition (2 request bersamaan), index ini akan menolak duplicate dan throw unique violation → RPC rollback otomatis.
- Validasi `PERFORM 1 FROM attendances ...` adalah first line of defense; unique index adalah second line of defense.

---

## 5. `current_role` (helper function)

| Aspek | Detail |
|-------|--------|
| Return | `text` — `'admin'`, `'kasir'`, atau `'authenticated'` (jika tidak ditemukan di profiles) |
| Keamanan | `STABLE SECURITY DEFINER` — membaca `profiles.role` via `auth.uid()` |
| Digunakan oleh | Semua RPC di atas → 12 RLS policies |

---

## Matriks Hak Akses (RBAC)

### Halaman

| Halaman | URL | Admin | Kasir |
|---------|-----|-------|-------|
| Dashboard | `index.html` | ✅ | ❌ (redirect ke `kasir.html`) |
| Member | `members.html` | ✅ | ❌ |
| Pembayaran | `payments.html` | ✅ | ❌ |
| Presensi | `attendance.html` | ✅ | ✅ |
| Trainer | `trainers.html` | ✅ | ❌ (menu disembunyikan) |
| Kasir | `kasir.html` | ✅ | ✅ (halaman utama kasir) |
| Login | `login.html` | ✅ | ✅ |

### Aksi (per tabel)

| Tabel | Operasi | Admin | Kasir | Mekanisme |
|-------|---------|-------|-------|-----------|
| **members** | SELECT | ✅ | ✅ | RLS policy `members_read` (deleted_at=is.null) |
| | INSERT | ✅ | ✅ | Via `create_member_with_membership` RPC |
| | UPDATE | ✅ | ❌ | RLS policy `members_write` — `current_role() = 'admin'` |
| | DELETE (soft) | ✅ | ❌ | RPC `soft_delete_member` guard + RLS |
| **member_memberships** | SELECT | ✅ | ✅ | RLS — all read |
| | INSERT | ✅ | ✅ | Via RPC (`create_member_with_membership`, `renew_membership`) |
| | UPDATE/DELETE | ❌ | ❌ | RLS — `false` untuk semua (RPC only) |
| **payments** | SELECT | ✅ | ✅ | RLS — all read |
| | INSERT | ✅ | ✅ | Via RPC (`renew_membership`) |
| | UPDATE/DELETE | ❌ | ❌ | RLS — `false` untuk semua (RPC only) |
| **attendances** | SELECT | ✅ | ✅ | RLS — all read |
| | INSERT | ✅ | ✅ | Via `checkin_member` RPC |
| | UPDATE/DELETE | ❌ | ❌ | RLS — `false` untuk semua (RPC only) |
| **membership_plans** | SELECT | ✅ | ✅ | RLS — all read |
| | INSERT/UPDATE/DELETE | ✅ | ❌ | RLS — `current_role() = 'admin'` |
| **trainers** | SELECT | ✅ | ✅ | RLS — all read |
| | INSERT/UPDATE/DELETE | ✅ | ❌ | RLS — `current_role() = 'admin'` |

### Route Guard (Frontend)

`auth.js` `checkAuth()`:
- Jika role = `'kasir'` dan halaman admin (`index.html`, `members.html`, `payments.html`, `trainers.html`) → redirect ke `kasir.html`
- Sidebar: elemen dengan class `.admin-only` di-set `display:none` untuk kasir
- Tombol delete member hanya tampil untuk admin

---

## Keamanan

- Semua fungsi menggunakan **`SECURITY DEFINER`** — berjalan sebagai pemilik fungsi (superuser), bukan user pemanggil.
- Setiap fungsi memeriksa **`public.current_role()`** di awal. `current_role()` adalah fungsi yang membaca `profiles.role` berdasarkan `auth.uid()`.
- Role yang diizinkan:
  - `create_member_with_membership` → admin, kasir
  - `renew_membership` → admin, kasir
  - `soft_delete_member` → admin **saja**
- `GRANT EXECUTE` diberikan ke role `authenticated` agar pengguna yang login bisa memanggil fungsi lewat REST API tanpa RLS bypass.

## Soft Delete — Aturan di Frontend

Semua query SELECT/UPDATE/INSERT terhadap tabel `members` **WAJIB** menyertakan filter:

```
deleted_at=is.null
```

Halaman yang TIDAK perlu filter:
- **Payments** → lihat histori pembayaran, perlu data meskipun member sudah dihapus
- **Attendance** → lihat histori presensi, perlu data meskipun member sudah dihapus
- **Halaman audit/recycle bin** (future) → perlu menampilkan data yang sudah dihapus

Penjagaan frontend tambahan:
- `checkin()` di kasir.html: verifikasi member tidak deleted sebelum INSERT attendance
- `renew_membership` RPC: sudah built-in check `deleted_at IS NOT NULL` di function level
