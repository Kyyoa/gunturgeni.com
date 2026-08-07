-- ============================================================
-- GYM MANAGEMENT — TRANSACTION + SOFT DELETE (final fix v2)
-- Fix: v_mem_id uuid (bukan bigint), plan_id uuid
-- ============================================================

ALTER TABLE public.members ADD COLUMN IF NOT EXISTS deleted_at timestamptz;
ALTER TABLE public.members ADD COLUMN IF NOT EXISTS deleted_by uuid REFERENCES auth.users(id);

DROP FUNCTION IF EXISTS public.create_member_with_membership(text,text,text,uuid);
DROP FUNCTION IF EXISTS public.create_member_with_membership(text,text,text,bigint);
DROP FUNCTION IF EXISTS public.renew_membership(bigint,bigint);
DROP FUNCTION IF EXISTS public.renew_membership(uuid,bigint);
DROP FUNCTION IF EXISTS public.renew_membership(uuid,uuid);
DROP FUNCTION IF EXISTS public.soft_delete_member(bigint);
DROP FUNCTION IF EXISTS public.soft_delete_member(uuid);

CREATE OR REPLACE FUNCTION public.create_member_with_membership(
  p_full_name text,
  p_email text,
  p_phone text DEFAULT '',
  p_plan_id uuid DEFAULT NULL
)
RETURNS json
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $func$
DECLARE
  v_member_id uuid;
  v_plan record;
  v_ends date;
  v_mem_id uuid;
BEGIN
  IF public.current_role() NOT IN ('admin','kasir') THEN
    RAISE EXCEPTION 'Unauthorized';
  END IF;
  INSERT INTO members (full_name, email, phone, status)
  VALUES (p_full_name, p_email, NULLIF(p_phone, ''), 'active')
  RETURNING id INTO v_member_id;
  IF p_plan_id IS NOT NULL THEN
    SELECT * INTO v_plan FROM membership_plans WHERE id = p_plan_id;
    IF NOT FOUND THEN RAISE EXCEPTION 'Plan not found'; END IF;
    v_ends := current_date + (v_plan.duration_days || ' days')::interval;
    INSERT INTO member_memberships (member_id, plan_id, starts_at, ends_at, status)
    VALUES (v_member_id, p_plan_id, current_date, v_ends, 'active')
    RETURNING id INTO v_mem_id;
    INSERT INTO payments (member_id, membership_id, amount, method, status, paid_at)
    VALUES (v_member_id, v_mem_id, v_plan.price, 'tunai', 'paid', now());
    UPDATE members SET membership_expires_at = v_ends WHERE id = v_member_id;
  END IF;
  RETURN json_build_object('id', v_member_id);
END;
$func$;

CREATE OR REPLACE FUNCTION public.renew_membership(
  p_member_id uuid,
  p_plan_id uuid
)
RETURNS json
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $func$
DECLARE
  v_plan record;
  v_starts date;
  v_ends date;
  v_mem_id uuid;
  v_last record;
BEGIN
  IF public.current_role() NOT IN ('admin','kasir') THEN
    RAISE EXCEPTION 'Unauthorized';
  END IF;
  IF EXISTS (SELECT 1 FROM members WHERE id = p_member_id AND deleted_at IS NOT NULL) THEN
    RAISE EXCEPTION 'Member sudah dihapus';
  END IF;
  SELECT * INTO v_plan FROM membership_plans WHERE id = p_plan_id;
  IF NOT FOUND THEN RAISE EXCEPTION 'Plan not found'; END IF;
  v_starts := current_date;
  SELECT * INTO v_last FROM member_memberships
   WHERE member_id = p_member_id
   ORDER BY ends_at DESC LIMIT 1;
  IF FOUND AND v_last.ends_at >= v_starts THEN
    v_starts := v_last.ends_at + 1;
  END IF;
  v_ends := v_starts + (v_plan.duration_days || ' days')::interval;
  INSERT INTO member_memberships (member_id, plan_id, starts_at, ends_at, status)
  VALUES (p_member_id, p_plan_id, v_starts, v_ends, 'active')
  RETURNING id INTO v_mem_id;
  INSERT INTO payments (member_id, membership_id, amount, method, status, paid_at)
  VALUES (p_member_id, v_mem_id, v_plan.price, 'tunai', 'paid', now());
  UPDATE members SET status = 'active', membership_expires_at = v_ends WHERE id = p_member_id;
  RETURN json_build_object('id', v_mem_id, 'ends_at', v_ends);
END;
$func$;

CREATE OR REPLACE FUNCTION public.soft_delete_member(
  p_member_id uuid
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $func$
BEGIN
  IF public.current_role() NOT IN ('admin') THEN
    RAISE EXCEPTION 'Hanya admin yang bisa hapus member';
  END IF;
  UPDATE members
  SET deleted_at = now(), deleted_by = auth.uid()
  WHERE id = p_member_id AND deleted_at IS NULL;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Member tidak ditemukan atau sudah dihapus';
  END IF;
END;
$func$;

GRANT EXECUTE ON FUNCTION public.create_member_with_membership TO authenticated;
GRANT EXECUTE ON FUNCTION public.renew_membership TO authenticated;
GRANT EXECUTE ON FUNCTION public.soft_delete_member TO authenticated;
