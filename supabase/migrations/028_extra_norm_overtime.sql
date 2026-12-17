-- Extra work calculated from the schedule (from December 2026; earlier months keep the old rule).
-- * Norm per person: schedule_people.week_days = work days per week (Cashier 5, Park 5, Pastrim 5, Mirëmbajtje 6;
--   null = part time, no norm). Month norm = calendar work days: Mon–Fri for 5, Mon–Sat for 6 (December 2026: 23 and 27).
--   Days credited = days with a regular shift + paid leave days (vjetor, mjekësor, special leave). Credited above the norm = extra days.
-- * Overtime: every regular shift longer than 8 hours gives the hours above 8 (07-16 = 1 h, 21-07 = 2 h).
--   Extra shifts (Extra row / approved "Punë extra"): 8 h or more = 1 extra day (+ hours above 8); shorter = hours.
--   Overtime hours are pooled: every 8 hours = 1 extra day, the rest is paid by the hour (daily rate / 8).
-- * Starred (*) extras still count for nothing. Holidays and unpaid sick leave as before.

alter table public.schedule_people add column if not exists week_days int check (week_days between 1 and 7);
update public.schedule_people set week_days = 5 where name in ('Clirim Sopi','Edon Bislimi','Musli Fazliu','Afrim Gerbeshi','Baki Zeneli','Lulzim Gashi','Bedrije Gashi','Florije Neziri','Sanie Hajdini') and week_days is null;
update public.schedule_people set week_days = 6 where name in ('Agim Islami','Arber Shkodra','Egzon Bellagoshi','Valton Mustafa') and week_days is null;

create or replace function public.payroll_calc(p_year int, p_month int)
returns table(person_id uuid, name text, "position" text, monthly numeric, daily_rate numeric, work_days int, extra_days int,
  holiday_days int, holiday_list text, base_pay numeric, extra_pay numeric, holiday_pay numeric, total numeric, missing_base boolean,
  unpaid_days int, unpaid_pay numeric, adj_amount numeric, adj_note text,
  week_days int, norm_days int, credited_days int, over_days int, extra_shift_days int, ot_hours numeric, ot_days int,
  extra_hours numeric, extra_hours_pay numeric, hourly_rate numeric, new_rules boolean)
language sql stable security definer set search_path = public as $$
  with b as (select make_date(p_year, p_month, 1) d0, (make_date(p_year, p_month, 1) + interval '1 month')::date d1,
                    make_date(p_year, p_month, 1) >= date '2026-12-01' nr),
  s as (
    select e.person_id, e.day, e.is_extra, e.value,
      (e.value ~ '^\s*\d{1,2}(:\d{2})?\s*[-–]\s*\d{1,2}') is_shift,
      (e.is_extra and e.value like '%*%') starred,
      m[1]::numeric + coalesce(m[2]::numeric, 0) / 60 h1, m[3]::numeric + coalesce(m[4]::numeric, 0) / 60 h2
    from schedule_entries e, b,
      lateral (select regexp_match(e.value, '^\s*(\d{1,2})(?::(\d{2}))?\s*[-–]\s*(\d{1,2})(?::(\d{2}))?')) r(m)
    where e.person_id is not null and e.day >= b.d0 and e.day < b.d1
  ),
  s2 as (select s.*, case when is_shift then round((case when h2 <= h1 then h2 + 24 else h2 end - h1) * 2) / 2 end hrs from s),
  d as (
    select s2.person_id, s2.day,
      bool_or(not is_extra and is_shift) reg,
      bool_or(is_extra and is_shift and not starred) ext,
      bool_or(not is_extra and not is_shift and (value ~* 'vjetor|mjek' or value ~* '^\s*pushim\s*\(')) lv,
      coalesce(sum(greatest(hrs - 8, 0)) filter (where not is_extra and is_shift), 0) reg_ot,
      count(*) filter (where is_extra and is_shift and not starred and hrs >= 8) ext_full,
      coalesce(sum(case when hrs >= 8 then hrs - 8 else hrs end) filter (where is_extra and is_shift and not starred), 0) ext_ot
    from s2 group by s2.person_id, s2.day
  ),
  agg as (
    select d.person_id,
      count(*) filter (where reg)::int reg_days,
      count(*) filter (where reg or ext)::int work_days,
      count(*) filter (where reg or lv)::int cred,
      count(*) filter (where ext)::int ext_days_old,
      coalesce(sum(ext_full), 0)::int ext_full,
      coalesce(sum(reg_ot), 0) + coalesce(sum(ext_ot), 0) ot,
      count(h.day) filter (where reg or ext)::int holiday_days,
      string_agg(to_char(h.day, 'DD.MM') || ' ' || h.name, ', ' order by h.day) filter (where reg or ext) holiday_list
    from d left join holidays h on h.day = d.day
    group by d.person_id
  ),
  u as (
    select sp.id person_id, sum(least(a.days, (least(a.to_date, b.d1 - 1) - greatest(a.from_date, b.d0) + 1)))::int unpaid_days
    from absences a join schedule_people sp on sp.user_id = a.user_id, b
    where a.leave_type = 'mjekesor_pp' and a.status = 'approved' and a.from_date < b.d1 and a.to_date >= b.d0
    group by sp.id
  ),
  adj as (
    select pa.person_id, sum(pa.amount) amount, string_agg(pa.note, '; ' order by pa.created_at) note
    from payroll_adjust pa where pa.year = p_year and pa.month = p_month group by pa.person_id
  ),
  r0 as (
    select p.id, p.name, p.position, pb.monthly, p.week_days,
      coalesce(a.reg_days, 0) reg_days, coalesce(a.work_days, 0) work_days, coalesce(a.cred, 0) cred,
      coalesce(a.holiday_days, 0) holiday_days, a.holiday_list,
      case when pb.monthly is not null then round(pb.monthly / 22, 2) else pb.daily end rate,
      coalesce(u.unpaid_days, 0) unpaid_days, coalesce(adj.amount, 0) adj_amount, adj.note adj_note,
      b.nr,
      case when b.nr and p.week_days is not null then (select count(*)::int from generate_series(b.d0, b.d1 - 1, interval '1 day') g where extract(isodow from g) <= p.week_days) end norm,
      case when b.nr then coalesce(a.ext_full, 0) else coalesce(a.ext_days_old, 0) end ext_shift_days,
      case when b.nr then coalesce(a.ot, 0) else 0 end ot
    from schedule_people p cross join b
    left join adj on adj.person_id = p.id
    left join u on u.person_id = p.id
    left join payroll_base pb on pb.person_id = p.id
    left join agg a on a.person_id = p.id
  ),
  r as (
    select r0.*,
      case when norm is not null then greatest(cred - norm, 0) else 0 end over_days,
      floor(ot / 8)::int ot_days,
      ot - 8 * floor(ot / 8) rest_hours
    from r0
  ),
  f as (
    select r.*, (ext_shift_days + over_days + ot_days) xdays,
      round(coalesce(rate, 0) / 8 * rest_hours, 2) hpay,
      coalesce(case when monthly is not null then monthly else reg_days * rate end, 0) bpay
    from r
  )
  select id, name, position, monthly, rate, work_days, xdays, holiday_days, holiday_list,
    bpay,
    coalesce(xdays * rate, 0) + hpay,
    coalesce(holiday_days * rate, 0),
    bpay + coalesce(xdays * rate, 0) + hpay + coalesce(holiday_days * rate, 0)
      - case when monthly is not null then coalesce(unpaid_days * rate, 0) else 0 end + adj_amount,
    rate is null,
    unpaid_days,
    case when monthly is not null then coalesce(unpaid_days * rate, 0) else 0 end,
    adj_amount, adj_note,
    week_days, norm, cred, over_days, ext_shift_days, ot, ot_days, rest_hours, hpay, round(rate / 8, 2), nr
  from f
  order by name;
$$;
revoke all on function public.payroll_calc(int, int) from public, anon, authenticated;

-- Admin view with the breakdown (used by the app).
create or replace function public.payroll_month2(p_year int, p_month int)
returns table(person_id uuid, name text, "position" text, monthly numeric, daily_rate numeric, work_days int, extra_days int,
  holiday_days int, holiday_list text, base_pay numeric, extra_pay numeric, holiday_pay numeric, total numeric, missing_base boolean,
  unpaid_days int, unpaid_pay numeric, adj_amount numeric, adj_note text,
  week_days int, norm_days int, credited_days int, over_days int, extra_shift_days int, ot_hours numeric, ot_days int,
  extra_hours numeric, extra_hours_pay numeric, hourly_rate numeric, new_rules boolean)
language sql stable security definer set search_path = public as $$
  select * from public.payroll_calc(p_year, p_month) where auth.uid() is null or public.is_admin();
$$;
revoke all on function public.payroll_month2(int, int) from public, anon;
grant execute on function public.payroll_month2(int, int) to authenticated;

-- Old signature kept (scheduled reminders), same numbers.
create or replace function public.payroll_month(p_year int, p_month int)
returns table(person_id uuid, name text, "position" text, monthly numeric, daily_rate numeric, work_days int, extra_days int,
  holiday_days int, holiday_list text, base_pay numeric, extra_pay numeric, holiday_pay numeric, total numeric, missing_base boolean,
  unpaid_days int, unpaid_pay numeric, adj_amount numeric, adj_note text)
language sql stable security definer set search_path = public as $$
  select person_id, name, position, monthly, daily_rate, work_days, extra_days, holiday_days, holiday_list, base_pay, extra_pay,
    holiday_pay, total, missing_base, unpaid_days, unpaid_pay, adj_amount, adj_note
  from public.payroll_calc(p_year, p_month) where auth.uid() is null or public.is_admin();
$$;

-- Extra days and hours per person for a year (staff see only their own, the admin everyone).
create or replace function public.extra_year(p_year int)
returns table(person_id uuid, extra_days int, extra_hours numeric)
language sql stable security definer set search_path = public as $$
  select c.person_id, sum(c.extra_days)::int, sum(c.extra_hours)
  from generate_series(1, 12) m, lateral public.payroll_calc(p_year, m) c
  where make_date(p_year, m, 1) <= current_date
    and (public.is_admin() or c.person_id in (select id from public.schedule_people where user_id = auth.uid()))
  group by c.person_id;
$$;
revoke all on function public.extra_year(int) from public, anon;
grant execute on function public.extra_year(int) to authenticated;

-- Payroll confirmation: slips keep the breakdown; the staff message shows extra days and hours.
create or replace function public.confirm_payroll(p_year int, p_month int)
returns int language plpgsql security definer set search_path = public as $$
declare r record; n int := 0; again boolean; mname text; body text;
begin
  if not public.is_admin() then raise exception 'Vetëm administratori mund ta konfirmojë listën e pagave.'; end if;
  again := exists (select 1 from payroll_confirm where year = p_year and month = p_month);
  mname := (array['janar','shkurt','mars','prill','maj','qershor','korrik','gusht','shtator','tetor','nëntor','dhjetor'])[p_month] || ' ' || p_year;
  delete from payroll_slips where year = p_year and month = p_month;
  for r in select pm.*, sp.user_id from payroll_calc(p_year, p_month) pm join schedule_people sp on sp.id = pm.person_id
           where not pm.missing_base loop
    insert into payroll_slips (person_id, year, month, user_id, data, total)
      values (r.person_id, p_year, p_month, r.user_id, to_jsonb(r) - 'user_id', r.total);
    if r.user_id is not null then
      body := 'Përshëndetje ' || split_part(r.name, ' ', 1) || ', paga juaj për ' || mname || ' është ' || eur_txt(r.total) || '.' || E'\n'
        || case when r.monthly is not null then '• Paga bazë: ' || eur_txt(r.base_pay)
                else '• Part time: ' || round(r.base_pay / nullif(r.daily_rate, 0)) || ' ditë × ' || eur_txt(r.daily_rate) || ' = ' || eur_txt(r.base_pay) end
        || case when r.extra_days > 0 or r.extra_hours > 0 then E'\n• Punë extra: ' || r.extra_days || ' ditë'
             || case when r.extra_hours > 0 then ' + ' || trim(to_char(r.extra_hours, 'FM990.0')) || ' orë' else '' end
             || ' = +' || eur_txt(r.extra_pay)
             || case when r.new_rules then ' (' || concat_ws(', ',
                  case when r.over_days > 0 then r.over_days || ' ditë mbi normën (' || r.norm_days || ')' end,
                  case when r.extra_shift_days > 0 then r.extra_shift_days || ' ndërrime extra' end,
                  case when r.ot_hours > 0 then trim(to_char(r.ot_hours, 'FM990.0')) || ' orë shtesë' end) || ')' else '' end
           else '' end
        || case when r.holiday_days > 0 then E'\n• Festa zyrtare në punë: ' || r.holiday_days || ' (' || r.holiday_list || ') = +' || eur_txt(r.holiday_pay) else '' end
        || case when r.unpaid_pay > 0 then E'\n• Pushim mjekësor pa pagesë: ' || r.unpaid_days || ' ditë = −' || eur_txt(r.unpaid_pay) else '' end
        || case when r.adj_amount <> 0 then E'\n• Ndryshim nga administratori: ' || case when r.adj_amount > 0 then '+' else '−' end || eur_txt(abs(r.adj_amount)) || coalesce(' (' || r.adj_note || ')', '') else '' end
        || E'\nPër pyetje, na kontaktoni.';
      insert into notifications (user_id, title, body)
        values (r.user_id, case when again then 'Paga e ' || mname || ' u përditësua' else 'Paga e ' || mname end, body);
    end if;
    n := n + 1;
  end loop;
  insert into payroll_confirm (year, month, confirmed_by) values (p_year, p_month, auth.uid())
    on conflict (year, month) do update set confirmed_at = now(), confirmed_by = excluded.confirmed_by, times = payroll_confirm.times + 1;
  return n;
end $$;
