-- ZEGO MUSIC Referral Wallet
-- Apply only after reviewing this migration. It preserves the existing package
-- approval behavior and adds a one-time TSh 5,000 reward for each referred
-- artist's first approved Solo subscription.

begin;

create table if not exists public.zego_referral_accounts (
  user_id uuid primary key references auth.users(id) on delete cascade,
  referral_code text not null unique,
  available_balance bigint not null default 0 check (available_balance >= 0),
  reserved_balance bigint not null default 0 check (reserved_balance >= 0),
  created_at timestamptz not null default now()
);

create table if not exists public.zego_referral_events (
  id uuid primary key default gen_random_uuid(),
  referrer_user_id uuid not null references auth.users(id) on delete restrict,
  referred_user_id uuid not null unique references auth.users(id) on delete restrict,
  subscription_id uuid not null unique references public.artist_subscriptions(id) on delete restrict,
  artist_name text,
  amount_tsh integer not null default 5000 check (amount_tsh = 5000),
  created_at timestamptz not null default now(),
  constraint zego_referral_no_self_referral check (referrer_user_id <> referred_user_id)
);

create table if not exists public.zego_referral_withdrawals (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete restrict,
  amount_tsh bigint not null check (amount_tsh >= 25000),
  phone text not null,
  network text not null,
  status text not null default 'pending'
    check (status in ('pending','approved','paid','rejected')),
  payment_reference text,
  reviewed_by uuid references auth.users(id),
  created_at timestamptz not null default now(),
  reviewed_at timestamptz,
  paid_at timestamptz
);

create index if not exists zego_referral_events_referrer_idx
  on public.zego_referral_events(referrer_user_id, created_at desc);
create index if not exists zego_referral_withdrawals_user_idx
  on public.zego_referral_withdrawals(user_id, created_at desc);
create index if not exists zego_referral_withdrawals_status_idx
  on public.zego_referral_withdrawals(status, created_at);

-- Give existing artists a referral code; create an account for new profiles.
insert into public.zego_referral_accounts(user_id, referral_code)
select ap.id, upper(substr(replace(gen_random_uuid()::text,'-',''),1,10))
from public.artist_profiles ap
on conflict (user_id) do nothing;

create or replace function public.zego_referral_profile_account()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  insert into public.zego_referral_accounts(user_id, referral_code)
  values (new.id, upper(substr(replace(gen_random_uuid()::text,'-',''),1,10)))
  on conflict (user_id) do nothing;
  return new;
end;
$$;

drop trigger if exists zego_referral_profile_account_trg on public.artist_profiles;
create trigger zego_referral_profile_account_trg
after insert on public.artist_profiles
for each row execute function public.zego_referral_profile_account();

-- Keep this function's existing admin approval/rejection behavior, then award
-- once only when an artist's Solo subscription is approved.
create or replace function public.zego_admin_review_package(
  p_subscription_id uuid,
  p_decision text
)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user_id uuid;
  v_package_code text;
  v_amount integer;
  v_status text;
  v_referral_code text;
  v_referrer_id uuid;
  v_artist_name text;
  v_rows integer;
begin
  if not exists (
    select 1 from public.zego_admins where user_id = auth.uid()
  ) then
    raise exception 'Admin access required';
  end if;

  if p_decision not in ('approve','reject') then
    raise exception 'Invalid decision';
  end if;

  select user_id, package_code, amount_tsh, status
    into v_user_id, v_package_code, v_amount, v_status
  from public.artist_subscriptions
  where id = p_subscription_id
  for update;

  if not found then
    raise exception 'Subscription not found';
  end if;

  if v_status <> 'pending' then
    raise exception 'Subscription is no longer pending';
  end if;

  if p_decision = 'approve' then
    update public.artist_subscriptions
      set status = 'active',
          starts_at = now(),
          ends_at = now() + interval '1 year'
    where id = p_subscription_id and status = 'pending';
  else
    update public.artist_subscriptions
      set status = 'rejected',
          starts_at = null,
          ends_at = null
    where id = p_subscription_id and status = 'pending';
  end if;

  get diagnostics v_rows = row_count;
  if v_rows <> 1 then
    raise exception 'Subscription status changed; refresh and try again';
  end if;

  if p_decision = 'approve' and v_package_code = 'solo' and v_amount = 30000
     and exists (
       select 1 from public.artist_profiles ap
       where ap.id = v_user_id and lower(ap.account_type) = 'artist'
     ) then
    select coalesce(raw_user_meta_data->>'zego_referral_code','')
      into v_referral_code
    from auth.users
    where id = v_user_id;

    v_referral_code := upper(trim(v_referral_code));

    if v_referral_code <> '' then
      select ra.user_id into v_referrer_id
      from public.zego_referral_accounts ra
      where ra.referral_code = v_referral_code;

      select ap.artist_name into v_artist_name
      from public.artist_profiles ap
      where ap.id = v_user_id;

      if v_referrer_id is not null
         and v_referrer_id <> v_user_id
         and not exists (
           select 1 from public.zego_referral_events e
           where e.referred_user_id = v_user_id
         ) then
        insert into public.zego_referral_events(
          referrer_user_id, referred_user_id, subscription_id, artist_name, amount_tsh
        )
        values (
          v_referrer_id, v_user_id, p_subscription_id, v_artist_name, 5000
        )
        on conflict do nothing;

        if found then
          update public.zego_referral_accounts
          set available_balance = available_balance + 5000
          where user_id = v_referrer_id;
        end if;
      end if;
    end if;
  end if;
end;
$$;

create or replace function public.zego_referral_dashboard()
returns jsonb
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid uuid := auth.uid();
  v_code text;
  v_balance bigint;
  v_count integer;
  v_referrals jsonb;
  v_withdrawals jsonb;
begin
  if v_uid is null then raise exception 'Login required'; end if;

  insert into public.zego_referral_accounts(user_id, referral_code)
  values (v_uid, upper(substr(replace(gen_random_uuid()::text,'-',''),1,10)))
  on conflict (user_id) do nothing;

  select referral_code, available_balance
    into v_code, v_balance
  from public.zego_referral_accounts
  where user_id = v_uid;

  select count(*)::integer into v_count
  from public.zego_referral_events
  where referrer_user_id = v_uid;

  select coalesce(jsonb_agg(jsonb_build_object(
    'artist_name', e.artist_name,
    'amount_tsh', e.amount_tsh,
    'created_at', e.created_at
  ) order by e.created_at desc), '[]'::jsonb)
  into v_referrals
  from public.zego_referral_events e
  where e.referrer_user_id = v_uid;

  select coalesce(jsonb_agg(jsonb_build_object(
    'id', w.id,
    'amount_tsh', w.amount_tsh,
    'phone', w.phone,
    'network', w.network,
    'status', w.status,
    'created_at', w.created_at
  ) order by w.created_at desc), '[]'::jsonb)
  into v_withdrawals
  from public.zego_referral_withdrawals w
  where w.user_id = v_uid;

  return jsonb_build_object(
    'referral_code', v_code,
    'available_balance', v_balance,
    'verified_referrals', v_count,
    'referrals', v_referrals,
    'withdrawals', v_withdrawals
  );
end;
$$;

create or replace function public.zego_request_referral_withdrawal(
  p_amount_tsh bigint,
  p_phone text,
  p_network text
)
returns uuid
language plpgsql
security definer
set search_path = public
as $$
declare
  v_uid uuid := auth.uid();
  v_id uuid;
begin
  if v_uid is null then raise exception 'Login required'; end if;
  if p_amount_tsh < 25000 then raise exception 'Minimum referral withdrawal is TSh 25,000'; end if;
  if p_phone !~ '^\+?[0-9 ]{9,16}$' then raise exception 'Invalid phone number'; end if;
  if nullif(trim(p_network),'') is null then raise exception 'Select a mobile network'; end if;

  update public.zego_referral_accounts
  set available_balance = available_balance - p_amount_tsh,
      reserved_balance = reserved_balance + p_amount_tsh
  where user_id = v_uid and available_balance >= p_amount_tsh;

  if not found then raise exception 'Insufficient available referral balance'; end if;

  insert into public.zego_referral_withdrawals(user_id, amount_tsh, phone, network)
  values (v_uid, p_amount_tsh, trim(p_phone), trim(p_network))
  returning id into v_id;

  return v_id;
end;
$$;

create or replace function public.zego_admin_referral_withdrawals()
returns table (
  id uuid,
  user_id uuid,
  artist_name text,
  amount_tsh bigint,
  phone text,
  network text,
  status text,
  created_at timestamptz
)
language plpgsql
security definer
set search_path = public
as $$
begin
  if not exists (select 1 from public.zego_admins where user_id = auth.uid()) then
    raise exception 'Admin access required';
  end if;

  return query
  select w.id, w.user_id, ap.artist_name, w.amount_tsh,
         w.phone, w.network, w.status, w.created_at
  from public.zego_referral_withdrawals w
  left join public.artist_profiles ap on ap.id = w.user_id
  order by w.created_at;
end;
$$;

create or replace function public.zego_admin_review_referral_withdrawal(
  p_withdrawal_id uuid,
  p_decision text,
  p_payment_reference text default null
)
returns void
language plpgsql
security definer
set search_path = public
as $$
declare
  v_user_id uuid;
  v_amount bigint;
  v_status text;
begin
  if not exists (select 1 from public.zego_admins where user_id = auth.uid()) then
    raise exception 'Admin access required';
  end if;

  if p_decision not in ('approve','reject','paid') then
    raise exception 'Invalid decision';
  end if;

  select user_id, amount_tsh, status
    into v_user_id, v_amount, v_status
  from public.zego_referral_withdrawals
  where id = p_withdrawal_id
  for update;

  if not found then raise exception 'Withdrawal not found'; end if;

  if p_decision = 'approve' then
    if v_status <> 'pending' then raise exception 'Only pending requests can be approved'; end if;
    update public.zego_referral_withdrawals
    set status = 'approved', reviewed_by = auth.uid(), reviewed_at = now()
    where id = p_withdrawal_id;
  elsif p_decision = 'reject' then
    if v_status not in ('pending','approved') then raise exception 'Withdrawal cannot be rejected'; end if;
    update public.zego_referral_accounts
    set available_balance = available_balance + v_amount,
        reserved_balance = reserved_balance - v_amount
    where user_id = v_user_id and reserved_balance >= v_amount;
    if not found then raise exception 'Reserved balance mismatch'; end if;
    update public.zego_referral_withdrawals
    set status = 'rejected', reviewed_by = auth.uid(), reviewed_at = now()
    where id = p_withdrawal_id;
  else
    if v_status <> 'approved' then raise exception 'Only approved withdrawals can be marked paid'; end if;
    if nullif(trim(p_payment_reference),'') is null then
      raise exception 'Payment reference is required';
    end if;
    update public.zego_referral_accounts
    set reserved_balance = reserved_balance - v_amount
    where user_id = v_user_id and reserved_balance >= v_amount;
    if not found then raise exception 'Reserved balance mismatch'; end if;
    update public.zego_referral_withdrawals
    set status = 'paid', payment_reference = trim(p_payment_reference),
        reviewed_by = auth.uid(), paid_at = now()
    where id = p_withdrawal_id;
  end if;
end;
$$;

create or replace function public.zego_public_gold_ambassador_profiles()
returns table (id uuid)
language sql
security definer
set search_path = public
as $$
  select e.referrer_user_id
  from public.zego_referral_events e
  group by e.referrer_user_id
  having count(*) >= 50;
$$;

alter table public.zego_referral_accounts enable row level security;
alter table public.zego_referral_events enable row level security;
alter table public.zego_referral_withdrawals enable row level security;

revoke all on public.zego_referral_accounts from anon, authenticated;
revoke all on public.zego_referral_events from anon, authenticated;
revoke all on public.zego_referral_withdrawals from anon, authenticated;

grant execute on function public.zego_referral_dashboard() to authenticated;
grant execute on function public.zego_request_referral_withdrawal(bigint,text,text) to authenticated;
grant execute on function public.zego_admin_referral_withdrawals() to authenticated;
grant execute on function public.zego_admin_review_referral_withdrawal(uuid,text,text) to authenticated;
grant execute on function public.zego_public_gold_ambassador_profiles() to anon, authenticated;

commit;
