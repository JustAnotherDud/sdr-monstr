-- 23 Dec 2026, two fixes:
-- close_cycle: the carry is only the cents of the eligible amount, not the profit that refilled the hole.
-- undo_last_investment: deposit and expense rows of the undone buy stay settled, not pending.

CREATE OR REPLACE FUNCTION public.close_cycle(p_dip boolean DEFAULT false, p_share_price numeric DEFAULT NULL::numeric, p_shares numeric DEFAULT NULL::numeric)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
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
    if v_hole >= 0 then
      update public.bottle_log set settled_at = v_now
       where invested_at is null and settled_at is null and not is_cash and source in ('profit', 'carry');
    end if;
    return jsonb_build_object('amount', 0, 'absorbed_cents', case when v_hole >= 0 then v_pool else 0 end, 'hole_cents', v_hole);
  end if;

  -- only the cents of what was eligible: the rest of the pool went into the hole
  v_rem := v_elig - v_amount * 100;
  insert into public.investments (invested_at, amount, share_price, shares)
  values (v_now, v_amount, p_share_price, p_shares) returning id into v_id;
  update public.bottle_log set invested_at = v_now
   where invested_at is null and settled_at is null and not is_cash and source in ('profit', 'carry');
  if v_rem > 0 then
    insert into public.bottle_log (created_at, qty, source, unit_value, value, carry_from)
    values (v_now, 1, 'carry', v_rem / 100.0, v_rem / 100.0, v_id);
  end if;
  return jsonb_build_object('amount', v_amount, 'remainder', v_rem / 100.0, 'hole_cents', v_hole);
end $function$;

CREATE OR REPLACE FUNCTION public.undo_last_investment()
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO 'public'
AS $function$
declare
  v_id uuid;
  v_at timestamptz;
  v_amount numeric;
  v_restored int;
begin
  lock table public.bottle_log in share row exclusive mode;
  select id, invested_at, amount into v_id, v_at, v_amount
  from public.investments order by invested_at desc limit 1 for update;
  if not found then raise exception 'no buys to undo'; end if;

  delete from public.bottle_log where carry_from = v_id and invested_at is null;
  -- deposits and expenses are never pending: keep them settled
  update public.bottle_log
     set invested_at = null,
         settled_at = case when is_cash or source = 'expense' then coalesce(settled_at, now()) else settled_at end
   where invested_at = v_at;
  get diagnostics v_restored = row_count;
  delete from public.investments where id = v_id;
  return jsonb_build_object('amount', v_amount, 'restored', v_restored);
end $function$;
