-- HBPL live auction (additive only)
create table public.auction_state (
  id int primary key default 1 check (id = 1),
  status text not null default 'ready' check (status in ('ready','live','paused','done')),
  current_reg uuid,
  bid int not null default 0,
  lead_slot int,
  version bigint not null default 0,
  updated_at timestamptz not null default now()
);
create table public.auction_teams (
  slot int primary key check (slot between 1 and 16),
  name text not null check (length(btrim(name)) between 1 and 30)
);
create unique index auction_teams_name_key on public.auction_teams (lower(name));
create table public.auction_players (
  registration_id uuid primary key references public.registrations(id) on delete cascade,
  number int not null unique,
  queue_pos int not null,
  attempts int not null default 0,
  status text not null default 'waiting' check (status in ('waiting','current','sold','unsold'))
);
alter table public.auction_state add foreign key (current_reg)
  references public.auction_players(registration_id) on delete set null;
create table public.auction_sales (
  registration_id uuid primary key references public.auction_players(registration_id) on delete cascade,
  slot int not null references public.auction_teams(slot),
  price int not null check (price >= 700),
  sold_by uuid not null,
  sold_at timestamptz not null default now()
);
create table public.auction_events (
  id bigint generated always as identity primary key,
  actor uuid not null,
  action text not null,
  data jsonb not null default '{}',
  undone boolean not null default false,
  created_at timestamptz not null default now()
);
insert into public.auction_state (id) values (1);
insert into public.auction_teams select n, 'Team ' || n from generate_series(1,16) n;

alter table public.auction_state enable row level security;
alter table public.auction_teams enable row level security;
alter table public.auction_players enable row level security;
alter table public.auction_sales enable row level security;
alter table public.auction_events enable row level security;
-- only the version/status row is readable directly (used for realtime); everything else goes through functions
create policy "Public can watch auction state" on public.auction_state for select to anon, authenticated using (true);
alter publication supabase_realtime add table public.auction_state;

create function public.auction_next() returns void language plpgsql security definer set search_path = '' as $$
declare v_next uuid; v_num int; v_pos int;
begin
  select coalesce(max(number),0), coalesce(max(queue_pos),0) into v_num, v_pos from public.auction_players;
  insert into public.auction_players (registration_id, number, queue_pos)
  select r.id, v_num + row_number() over w, v_pos + row_number() over w
    from public.registrations r
   where r.registration_status = 'approved'
     and not exists (select 1 from public.auction_players p where p.registration_id = r.id)
  window w as (order by r.application_no);
  select p.registration_id into v_next from public.auction_players p
    join public.registrations r on r.id = p.registration_id and r.registration_status = 'approved'
   where p.status = 'waiting' order by p.attempts, p.queue_pos limit 1;
  update public.auction_players set status = 'current' where registration_id = v_next;
  update public.auction_state set current_reg = v_next, bid = 0, lead_slot = null,
         status = case when v_next is null then 'done' else status end where id = 1;
end $$;

create function public.auction_admin(p_action text, p_version bigint default null, p_slot int default null, p_name text default null)
returns void language plpgsql security definer set search_path = '' as $$
declare s public.auction_state; p public.auction_players; e public.auction_events;
  v_amount int; v_spent int; v_count int; v_uid uuid := auth.uid();
begin
  if not public.is_hbpl_admin() then raise exception 'Sirf admin ye kar sakta hai'; end if;
  select * into s from public.auction_state where id = 1 for update;
  if p_action in ('bid','clear','sold','unsold','undo') and p_version is distinct from s.version then
    raise exception 'Screen purani thi, dobara dabaiye';
  end if;
  if p_action in ('bid','clear','sold','unsold') and (s.status <> 'live' or s.current_reg is null) then
    raise exception 'Auction abhi live nahi hai';
  end if;

  if p_action = 'start' then
    if s.status <> 'ready' then raise exception 'Auction pehle hi shuru ho chuka hai'; end if;
    if not exists (select 1 from public.registrations where registration_status = 'approved') then
      raise exception 'Koi approved player nahi hai'; end if;
    update public.auction_state set status = 'live' where id = 1;
    perform public.auction_next();
  elsif p_action = 'pause' and s.status = 'live' then
    update public.auction_state set status = 'paused' where id = 1;
  elsif p_action = 'resume' and s.status = 'paused' then
    update public.auction_state set status = 'live' where id = 1;
  elsif p_action = 'bid' then
    if not exists (select 1 from public.auction_teams where slot = p_slot) then raise exception 'Team nahi mili'; end if;
    if s.lead_slot = p_slot then raise exception 'Ye team pehle se aage hai'; end if;
    v_amount := case when s.lead_slot is null then 700 else s.bid + 100 end;
    select coalesce(sum(price),0), count(*) into v_spent, v_count from public.auction_sales where slot = p_slot;
    if v_count >= 11 then raise exception 'Is team ke 11 players poore hain'; end if;
    if v_spent + v_amount > 28000 then raise exception 'Is team ke paas itna purse nahi hai'; end if;
    update public.auction_state set bid = v_amount, lead_slot = p_slot where id = 1;
  elsif p_action = 'clear' then
    update public.auction_state set bid = 0, lead_slot = null where id = 1;
  elsif p_action in ('sold','unsold') then
    if p_action = 'sold' and s.lead_slot is null then raise exception 'Pehle kisi team ki bid lagaiye'; end if;
    select * into p from public.auction_players where registration_id = s.current_reg for update;
    insert into public.auction_events (actor, action, data) values (v_uid, p_action, jsonb_build_object(
      'reg', p.registration_id, 'attempts', p.attempts, 'queue_pos', p.queue_pos,
      'bid', s.bid, 'lead', s.lead_slot));
    if p_action = 'sold' then
      insert into public.auction_sales (registration_id, slot, price, sold_by)
      values (p.registration_id, s.lead_slot, s.bid, v_uid);
      update public.auction_players set status = 'sold' where registration_id = p.registration_id;
    elsif p.attempts = 0 then
      update public.auction_players set status = 'waiting', attempts = 1 where registration_id = p.registration_id;
    else
      update public.auction_players set status = 'unsold' where registration_id = p.registration_id;
    end if;
    perform public.auction_next();
  elsif p_action = 'undo' then
    select * into e from public.auction_events where action in ('sold','unsold') and not undone order by id desc limit 1;
    if e.id is null then raise exception 'Undo karne ko kuch nahi hai'; end if;
    update public.auction_players set status = 'waiting' where status = 'current';
    delete from public.auction_sales where registration_id = (e.data->>'reg')::uuid;
    update public.auction_players set status = 'current', attempts = (e.data->>'attempts')::int,
           queue_pos = (e.data->>'queue_pos')::int where registration_id = (e.data->>'reg')::uuid;
    update public.auction_state set current_reg = (e.data->>'reg')::uuid, bid = (e.data->>'bid')::int,
           lead_slot = (e.data->>'lead')::int,
           status = case when status = 'paused' then 'paused' else 'live' end where id = 1;
    update public.auction_events set undone = true where id = e.id;
    insert into public.auction_events (actor, action, data) values (v_uid, 'undo', e.data);
  elsif p_action = 'rename' then
    if length(btrim(coalesce(p_name,''))) not between 1 and 30 then raise exception 'Naam 1 se 30 akshar ka rakhiye'; end if;
    if exists (select 1 from public.auction_teams where lower(name) = lower(btrim(p_name)) and slot <> p_slot) then
      raise exception 'Ye naam doosri team ka hai'; end if;
    update public.auction_teams set name = btrim(p_name) where slot = p_slot;
    if not found then raise exception 'Team nahi mili'; end if;
  elsif p_action = 'reset' then
    if not exists (select 1 from public.profiles where id = v_uid and role = 'super_admin') then
      raise exception 'Reset sirf super admin kar sakta hai'; end if;
    update public.auction_state set status = 'ready', current_reg = null, bid = 0, lead_slot = null where id = 1;
    delete from public.auction_sales where true;
    delete from public.auction_players where true;
    update public.auction_events set undone = true where true;
    insert into public.auction_events (actor, action) values (v_uid, 'reset');
  else
    raise exception 'Ye action abhi nahi ho sakta';
  end if;
  update public.auction_state set version = version + 1, updated_at = now() where id = 1;
end $$;

-- public-safe snapshot: no mobile, address, payment or family details
create function public.auction_snapshot() returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object(
    'status', s.status, 'bid', s.bid, 'lead', s.lead_slot, 'version', s.version,
    'total', case when s.status = 'ready'
              then (select count(*) from public.registrations where registration_status = 'approved')
              else (select count(*) from public.auction_players) end,
    'unsold', (select count(*) from public.auction_players where status = 'unsold'),
    'player', (select jsonb_build_object('number', p.number, 'uid', r.application_no, 'name', r.player_name,
                 'role', coalesce(r.player_category, r.role), 'photo', r.player_photo_path, 'again', p.attempts > 0)
                 from public.auction_players p join public.registrations r on r.id = p.registration_id
                where p.registration_id = s.current_reg),
    'teams', (select jsonb_agg(jsonb_build_object('slot', t.slot, 'name', t.name,
                 'spent', (select coalesce(sum(price),0) from public.auction_sales x where x.slot = t.slot),
                 'count', (select count(*) from public.auction_sales x where x.slot = t.slot)) order by t.slot)
                from public.auction_teams t),
    'sales', coalesce((select jsonb_agg(jsonb_build_object('uid', r.application_no, 'name', r.player_name,
                 'slot', x.slot, 'price', x.price) order by x.sold_at, r.application_no)
                from public.auction_sales x join public.registrations r on r.id = x.registration_id), '[]'::jsonb))
  from public.auction_state s where s.id = 1
$$;

-- only photos of players already shown in the auction become viewable
create function public.auction_photo_is_public(p_name text) returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.auction_players p join public.registrations r on r.id = p.registration_id
    where r.player_photo_path = p_name and (p.status in ('current','sold','unsold') or p.attempts > 0))
$$;
create policy "Public can view auction player photos" on storage.objects for select to anon, authenticated
  using (bucket_id = 'registration-photos' and public.auction_photo_is_public(name));

revoke execute on function public.auction_next() from public, anon, authenticated;
revoke execute on function public.auction_admin(text,bigint,int,text) from public, anon;
grant execute on function public.auction_admin(text,bigint,int,text) to authenticated;
grant execute on function public.auction_snapshot() to anon, authenticated;
grant execute on function public.auction_photo_is_public(text) to anon, authenticated;
