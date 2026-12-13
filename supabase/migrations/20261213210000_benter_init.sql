-- Applied to the fillsign Supabase project (qxicmbqqyedtggaowvrr).
create table if not exists public.benter_devices (
  device_id text primary key,
  secret_hash text not null,
  snapshot jsonb,
  snapshot_updated_at timestamptz,
  created_at timestamptz not null default now()
);
comment on table public.benter_devices is 'benter: one row per install of the Benter iOS/Mac app, with its cloud backup (races, paper bets, model settings). device_id is a random per-install id, not a person; secret_hash is SHA-256 of the device secret. Service role only, via the benter-api edge function; no client policies.';
alter table public.benter_devices enable row level security;

create table if not exists public.benter_ai_usage (
  device_id text not null,
  day date not null,
  count integer not null default 0,
  primary key (device_id, day)
);
comment on table public.benter_ai_usage is 'benter: per-install daily counter for AI calls (rate limiting); device_id ''*'' is the all-installs total. No content stored. Service role only, via the benter-api edge function; no client policies.';
alter table public.benter_ai_usage enable row level security;

create or replace function public.benter_bump_usage(p_device text, p_limit integer)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare n integer;
begin
  insert into public.benter_ai_usage (device_id, day, count)
  values (p_device, (now() at time zone 'utc')::date, 1)
  on conflict (device_id, day) do update set count = public.benter_ai_usage.count + 1
  returning count into n;
  return n <= p_limit;
end;
$$;
revoke all on function public.benter_bump_usage(text, integer) from public, anon, authenticated;
grant execute on function public.benter_bump_usage(text, integer) to service_role;
