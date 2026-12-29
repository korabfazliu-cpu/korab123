-- 2026-12-29: per person, per month norm override (payroll_norm). payroll_calc uses the override, otherwise 22 (migration 029).
-- First row: Valton Mustafa December 2026 = 23, so Pagat, Pasqyra, his page and a later confirm_payroll all show 8 extra days / 1,099.05 €.
create table if not exists public.payroll_norm (
  person_id uuid not null references public.schedule_people(id) on delete cascade,
  year int not null,
  month int not null check (month between 1 and 12),
  norm_days int not null check (norm_days between 0 and 31),
  note text,
  primary key (person_id, year, month)
);
alter table public.payroll_norm enable row level security;
create policy "payroll_norm admin all" on public.payroll_norm for all using (public.is_admin()) with check (public.is_admin());
insert into public.payroll_norm (person_id, year, month, norm_days, note)
values ('cc446ed9-cf8c-47e1-86b8-98480e3cc129', 2026, 12, 23, 'Valton Mustafa: norma 23 ditë (e hënë–e premte e dhjetorit), sipas kërkesës së administratorit 29.12.2026')
on conflict (person_id, year, month) do update set norm_days = excluded.norm_days, note = excluded.note;
-- payroll_calc: same as 029 except the norm line:
--   case when b.nr and p.week_days is not null then coalesce(
--     (select pn.norm_days from payroll_norm pn where pn.person_id = p.id and pn.year = p_year and pn.month = p_month), 22) end norm,
