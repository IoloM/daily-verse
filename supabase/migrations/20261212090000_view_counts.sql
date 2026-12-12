-- Anonymous view counts: how many people opened each day's passage.
--
-- No cookies and nothing stored on visitors' devices. A "visitor" is a one-way hash of their
-- network address and browser mixed with a random salt that is replaced every UK day; old salts
-- are deleted, so nobody can be recognised from one day to the next or traced back.
-- The admin's own visits and obvious robots are not counted.

create table public.view_salts (
  day date primary key,
  salt text not null
);
alter table public.view_salts enable row level security; -- no policies: private

create table public.post_views (
  post_id uuid not null references public.posts (id) on delete cascade,
  view_day date not null,
  visitor text not null,
  hits int not null default 1,
  first_seen timestamptz not null default now(),
  primary key (post_id, view_day, visitor)
);
create index post_views_day on public.post_views (view_day);
alter table public.post_views enable row level security; -- no policies: only the functions below

create or replace function public.record_view(p_post_id uuid)
returns void
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  h json;
  ip text;
  ua text;
  d date := public.uk_today();
  s text;
begin
  if public.is_admin() then
    return; -- the admin's own visits don't count
  end if;
  if not exists (select 1 from public.posts p where p.id = p_post_id and p.post_date <= d) then
    return;
  end if;
  begin
    h := nullif(current_setting('request.headers', true), '')::json;
  exception when others then
    h := null;
  end;
  if h is null then
    return;
  end if;
  ip := btrim(coalesce(h ->> 'cf-connecting-ip', h ->> 'x-real-ip', split_part(h ->> 'x-forwarded-for', ',', 1), ''));
  ua := coalesce(h ->> 'user-agent', '');
  if ip = '' or ua ~* '(bot|crawl|spider|slurp|headless|lighthouse|pingdom|uptime|preview)' then
    return;
  end if;

  -- today's salt, made on first use; older ones are thrown away
  select vs.salt into s from public.view_salts vs where vs.day = d;
  if s is null then
    insert into public.view_salts (day, salt) values (d, encode(extensions.gen_random_bytes(32), 'hex'))
    on conflict (day) do nothing;
    select vs.salt into s from public.view_salts vs where vs.day = d;
    delete from public.view_salts vs where vs.day < d;
  end if;

  insert into public.post_views as v (post_id, view_day, visitor)
  values (p_post_id, d, encode(extensions.digest(ip || '|' || ua || '|' || s, 'sha256'), 'hex'))
  on conflict (post_id, view_day, visitor) do update set hits = least(v.hits + 1, 50);
end $$;

-- For the admin page: per day's passage, how many people opened it (each person counted once a day),
-- how many of them on the day itself, and total opens. Returns nothing for anyone but the admin.
create or replace function public.view_stats(p_from date default null, p_to date default null)
returns table (post_id uuid, post_date date, reference text, people bigint, on_the_day bigint, views bigint)
language sql
stable
security definer
set search_path = ''
as $$
  select p.id, p.post_date, p.reference,
         count(v.visitor) as people,
         count(v.visitor) filter (where v.view_day = p.post_date) as on_the_day,
         coalesce(sum(v.hits), 0)::bigint as views
  from public.posts p
  left join public.post_views v on v.post_id = p.id
  where public.is_admin()
    and (p_from is null or p.post_date >= p_from)
    and (p_to is null or p.post_date <= p_to)
  group by p.id, p.post_date, p.reference
  order by p.post_date
$$;

revoke all on public.view_salts, public.post_views from anon, authenticated;
revoke execute on function public.record_view(uuid) from public;
grant execute on function public.record_view(uuid) to anon, authenticated;
revoke execute on function public.view_stats(date, date) from public, anon;
grant execute on function public.view_stats(date, date) to authenticated;
