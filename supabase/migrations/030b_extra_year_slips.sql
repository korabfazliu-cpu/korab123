-- 2026-12-29: a month that has a pay slip counts the slip's extra days and hours (what the staff member was told),
-- otherwise the live calculation. Used for "Punë extra" on staff pages and the Stafi table.
-- Context: Valton Mustafa got a December slip computed by hand with norm 23 (8 days, 1,099.05 €) while payroll_calc still uses 22.
create or replace function public.extra_year(p_year int)
returns table(person_id uuid, extra_days int, extra_hours numeric)
language sql stable security definer set search_path = public as $$
  select c.person_id,
    sum(coalesce((s.data->>'extra_days')::int, c.extra_days))::int,
    sum(coalesce((s.data->>'extra_hours')::numeric, case when s.person_id is not null then 0 end, c.extra_hours))
  from generate_series(1, 12) m
  cross join lateral public.payroll_calc(p_year, m) c
  left join public.payroll_slips s on s.person_id = c.person_id and s.year = p_year and s.month = m
  where make_date(p_year, m, 1) <= current_date
    and (public.is_admin() or c.person_id in (select id from public.schedule_people where user_id = auth.uid()))
  group by c.person_id;
$$;
