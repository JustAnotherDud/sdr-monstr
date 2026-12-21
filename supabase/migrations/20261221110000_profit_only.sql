-- Profit-only investing (21 Dec 2026).
-- Only real profit is bought. Past non-profit money already invested (plus expenses)
-- is a "hole" (H) that new profit refills before any new buy. Exception: a dip buy,
-- when the share price is below the average cost, buys the cycle's pending profit.
-- H (cents) = sum(investments.amount) + expenses - (profit + seed_profit), all-time.
-- Already applied to project yvsjchzvoikqlpbqsphs; kept here as a record.

alter table public.bottle_log add column is_cash boolean not null default false;
alter table public.bottle_log add column settled_at timestamptz;
comment on column public.bottle_log.is_cash is 'Non-profit money (deposit, seed_deposit, the old mixed carry): never bought, shown as Cash Not Invested.';
comment on column public.bottle_log.settled_at is 'Closed without a buy: cash handed back or spent, profit absorbed into the hole, expenses on insert.';

-- the old mixed carry (1.00) is non-profit cash
update public.bottle_log set is_cash = true
where source in ('deposit', 'seed_deposit') or (source = 'carry' and invested_at is null);

create function public.bottle_log_set_flags() returns trigger
language plpgsql set search_path = public as $$
begin
  if new.source in ('deposit', 'seed_deposit') then new.is_cash := true;
  elsif new.source in ('profit', 'seed_profit', 'expense') then new.is_cash := false;
  end if;
  if tg_op = 'INSERT' and new.source = 'expense' then new.settled_at := coalesce(new.settled_at, new.created_at); end if;
  return new;
end $$;
create trigger bottle_log_flags before insert or update of source on public.bottle_log
  for each row execute function public.bottle_log_set_flags();

-- close_cycle replaces mark_invested.
create function public.close_cycle(p_dip boolean default false, p_share_price numeric default null, p_shares numeric default null)
returns jsonb language plpgsql security invoker set search_path = public as $$
declare
  v_now timestamptz := now();
  v_pool bigint; v_hole bigint; v_elig bigint; v_amount bigint; v_rem bigint; v_id uuid;
begin
  if p_share_price is not null and p_share_price <= 0 then raise exception 'share price must be positive'; end if;
  if p_shares is not null and p_shares <= 0 then raise exception 'shares must be positive'; end if;
  lock table public.bottle_log in share row exclusive mode;

  select coalesce(sum(round(value * 100)), 0)::bigint into v_pool from public.bottle_log
   where invested_at is null and settled_at is null and not is_cash and source in ('profit', 'carry');
  select (coalesce((select sum(round(amount * 100)) from public.investments), 0)
        - coalesce((select sum(round(value * 100)) from public.bottle_log where source = 'expense'), 0)
        - coalesce((select sum(round(value * 100)) from public.bottle_log where source in ('profit', 'seed_profit')), 0))::bigint
    into v_hole;

  v_elig := case when p_dip then v_pool else least(v_pool, greatest(0, -v_hole)) end;
  v_amount := floor(v_elig / 100.0)::bigint;

  if v_amount < 1 then
    if p_dip then raise exception 'dip buy needs at least 1 euro of pending profit (% cents)', v_pool; end if;
    if v_hole >= 0 then  -- hole still open: this cycle's profit is absorbed, not bought
      update public.bottle_log set settled_at = v_now
       where invested_at is null and settled_at is null and not is_cash and source in ('profit', 'carry');
    end if;
    return jsonb_build_object('amount', 0, 'absorbed_cents', case when v_hole >= 0 then v_pool else 0 end, 'hole_cents', v_hole);
  end if;

  v_rem := v_pool - v_amount * 100;
  insert into public.investments (invested_at, amount, share_price, shares)
  values (v_now, v_amount, p_share_price, p_shares) returning id into v_id;
  update public.bottle_log set invested_at = v_now
   where invested_at is null and settled_at is null and not is_cash and source in ('profit', 'carry');
  if v_rem > 0 then
    insert into public.bottle_log (created_at, qty, source, unit_value, value, carry_from)
    values (v_now, 1, 'carry', v_rem / 100.0, v_rem / 100.0, v_id);
  end if;
  return jsonb_build_object('amount', v_amount, 'remainder', v_rem / 100.0, 'hole_cents', v_hole);
end $$;

create function public.settle_cash() returns numeric
language plpgsql security invoker set search_path = public as $$
declare v numeric;
begin
  select coalesce(sum(value), 0) into v from public.bottle_log where is_cash and invested_at is null and settled_at is null;
  update public.bottle_log set settled_at = now() where is_cash and invested_at is null and settled_at is null;
  return v;
end $$;

drop function public.mark_invested(numeric, numeric);
revoke all on function public.close_cycle(boolean, numeric, numeric) from public, anon;
revoke all on function public.settle_cash() from public, anon;
grant execute on function public.close_cycle(boolean, numeric, numeric) to authenticated;
grant execute on function public.settle_cash() to authenticated;

-- Follow-up (21 Dec 2026): non-profit cash is hidden from Home. Deposit rows are settled on
-- insert, open cash was settled, settle_cash() dropped. Trigger bottle_log_set_flags updated
-- (deposit / seed_deposit settle on insert; a row edited back to profit re-opens).
