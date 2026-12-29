-- 2026-12-29: extra work on staff pages counts per month (starts from 0 each month), with holidays worked.
-- A month with a pay slip uses the slip's values. The app calls extra_month for the current month.
create or replace function public.extra_month(p_year int, p_month int)
returns table(person_id uuid, extra_days int, extra_hours numeric, holiday_days int)
language sql stable security definer set search_path = public as $$
  select c.person_id,
    coalesce((s.data->>'extra_days')::int, c.extra_days),
    coalesce((s.data->>'extra_hours')::numeric, case when s.person_id is not null then 0 end, c.extra_hours),
    coalesce((s.data->>'holiday_days')::int, c.holiday_days)
  from public.payroll_calc(p_year, p_month) c
  left join public.payroll_slips s on s.person_id = c.person_id and s.year = p_year and s.month = p_month
  where public.is_admin() or c.person_id in (select id from public.schedule_people where user_id = auth.uid());
$$;
revoke all on function public.extra_month(int, int) from public, anon;
grant execute on function public.extra_month(int, int) to authenticated;
