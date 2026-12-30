-- 2026-12-30: schedule_entries.pay_month (first day of a month): the entry is paid in that month instead of its day's month.
-- payroll_calc: entries count where (pay_month is null and day in month) or pay_month = month start.
-- First use: extras on 31.12.2026 of Agim Islami (15-21) and Besian Osmani (07-15) are paid with January 2027 (December already closed).
alter table public.schedule_entries add column if not exists pay_month date check (pay_month is null or extract(day from pay_month) = 1);
-- payroll_calc: same as 030c except the s CTE filter:
--   where e.person_id is not null and ((e.pay_month is null and e.day >= b.d0 and e.day < b.d1) or e.pay_month = b.d0)
update public.schedule_entries e set pay_month = date '2027-01-01'
from public.schedule_people p
where p.id = e.person_id and p.name in ('Agim Islami','Besian Osmani') and e.day = date '2026-12-31' and e.is_extra;
