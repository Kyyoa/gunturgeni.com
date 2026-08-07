-- ============================================================
-- RBAC + QR ATTENDANCE VALIDATION
-- ============================================================

-- 1. Helper: current_role()
CREATE OR REPLACE FUNCTION public.current_role()
RETURNS text LANGUAGE sql STABLE SECURITY DEFINER SET search_path = public
AS $$ SELECT COALESCE((SELECT role FROM public.profiles WHERE id = auth.uid()),'kasir') $$;

-- 2. Unique constraint: 1 attendance per member per day
CREATE UNIQUE INDEX IF NOT EXISTS attendances_member_date_idx
  ON public.attendances (member_id, (checked_in_at::date));

-- 3. Enable RLS
ALTER TABLE public.profiles ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.membership_plans ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.trainers ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.attendances ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.payments ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.member_memberships ENABLE ROW LEVEL SECURITY;

-- 4. Profiles: read own only
DROP POLICY IF EXISTS profiles_read ON public.profiles;
CREATE POLICY profiles_read ON public.profiles
  FOR SELECT USING (id = auth.uid());

-- 5. Trainers: admin-only write, all read
DROP POLICY IF EXISTS trainers_read ON public.trainers;
CREATE POLICY trainers_read ON public.trainers FOR SELECT USING (true);
DROP POLICY IF EXISTS trainers_write ON public.trainers;
CREATE POLICY trainers_write ON public.trainers
  FOR ALL USING (public.current_role() = 'admin')
  WITH CHECK (public.current_role() = 'admin');

-- 6. Membership plans: admin-only write, all read
DROP POLICY IF EXISTS plans_read ON public.membership_plans;
CREATE POLICY plans_read ON public.membership_plans FOR SELECT USING (true);
DROP POLICY IF EXISTS plans_write ON public.membership_plans;
CREATE POLICY plans_write ON public.membership_plans
  FOR ALL USING (public.current_role() = 'admin')
  WITH CHECK (public.current_role() = 'admin');

-- 7. Attendances: no direct writes (RPC only), all read
DROP POLICY IF EXISTS attendances_read ON public.attendances;
CREATE POLICY attendances_read ON public.attendances FOR SELECT USING (true);
DROP POLICY IF EXISTS attendances_write ON public.attendances;
CREATE POLICY attendances_write ON public.attendances
  FOR ALL USING (false) WITH CHECK (false);

-- 8. Payments: no direct writes (RPC only), all read
DROP POLICY IF EXISTS payments_read ON public.payments;
CREATE POLICY payments_read ON public.payments FOR SELECT USING (true);
DROP POLICY IF EXISTS payments_write ON public.payments;
CREATE POLICY payments_write ON public.payments
  FOR ALL USING (false) WITH CHECK (false);

-- 9. Member memberships: no direct writes (RPC only), all read
DROP POLICY IF EXISTS member_memberships_read ON public.member_memberships;
CREATE POLICY member_memberships_read ON public.member_memberships FOR SELECT USING (true);
DROP POLICY IF EXISTS member_memberships_write ON public.member_memberships;
CREATE POLICY member_memberships_write ON public.member_memberships
  FOR ALL USING (false) WITH CHECK (false);

-- 10. checkin_member RPC: full backend validation
DROP FUNCTION IF EXISTS public.checkin_member(uuid);
CREATE OR REPLACE FUNCTION public.checkin_member(p_member_id uuid)
RETURNS json LANGUAGE plpgsql SECURITY DEFINER SET search_path = public AS $CK$
DECLARE
  v_deleted timestamptz;
  v_today date := current_date;
  v_att_id int8;
BEGIN
  IF public.current_role() NOT IN ('admin','kasir') THEN
    RAISE EXCEPTION 'Unauthorized';
  END IF;
  SELECT deleted_at INTO v_deleted FROM public.members WHERE id = p_member_id;
  IF NOT FOUND THEN RETURN json_build_object('ok',false,'error','Member tidak ditemukan'); END IF;
  IF v_deleted IS NOT NULL THEN RETURN json_build_object('ok',false,'error','Member telah dihapus'); END IF;
  PERFORM 1 FROM public.attendances WHERE member_id = p_member_id AND checked_in_at::date = v_today;
  IF FOUND THEN RETURN json_build_object('ok',false,'error','Member sudah melakukan check-in hari ini'); END IF;
  PERFORM 1 FROM public.member_memberships
   WHERE member_id = p_member_id AND status = 'active' AND ends_at >= v_today;
  IF NOT FOUND THEN RETURN json_build_object('ok',false,'error','Membership sudah berakhir'); END IF;
  INSERT INTO public.attendances (member_id, source, checked_in_at)
  VALUES (p_member_id, 'qr', now()) RETURNING id INTO v_att_id;
  RETURN json_build_object('ok',true,'id',v_att_id);
END;
$CK$;
GRANT EXECUTE ON FUNCTION public.checkin_member TO authenticated;
