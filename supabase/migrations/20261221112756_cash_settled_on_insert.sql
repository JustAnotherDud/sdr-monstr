-- Non-profit money is settled on insert (21 Dec 2026): it only shows in History and Stats.
-- Already applied to project yvsjchzvoikqlpbqsphs; copied here from supabase_migrations as a record.

create or replace function public.bottle_log_set_flags() returns trigger
language plpgsql set search_path = public as $$
begin
  if new.source in ('deposit', 'seed_deposit') then
    new.is_cash := true;
    if new.invested_at is null then new.settled_at := coalesce(new.settled_at, now()); end if;
  elsif new.source in ('profit', 'seed_profit', 'expense') then
    new.is_cash := false;
    if tg_op = 'UPDATE' and old.is_cash and new.source = 'profit' and new.invested_at is null and new.settled_at is not null then
      new.settled_at := null;
    end if;
  end if;
  if tg_op = 'INSERT' and new.source = 'expense' then new.settled_at := coalesce(new.settled_at, new.created_at); end if;
  return new;
end $$;

update public.bottle_log set settled_at = now() where is_cash and invested_at is null and settled_at is null;
drop function public.settle_cash();
