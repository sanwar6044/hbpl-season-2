-- player queue for admin, repeat bidding by the same team, and one-step bid reduction
alter table public.auction_state add column bid_history jsonb not null default '[]';

create function public.auction_sync() returns void language plpgsql security definer set search_path = '' as $$
declare v_num int; v_pos int; v_new int;
begin
  select coalesce(max(number),0), coalesce(max(queue_pos),0) into v_num, v_pos from public.auction_players;
  insert into public.auction_players (registration_id, number, queue_pos)
  select r.id, v_num + row_number() over w, v_pos + row_number() over w
    from public.registrations r
   where r.registration_status = 'approved'
     and not exists (select 1 from public.auction_players p where p.registration_id = r.id)
  window w as (order by r.application_no);
  get diagnostics v_new = row_count;
  -- players waiting for their second chance stay at the end
  if v_new > 0 then
    update public.auction_players set queue_pos = queue_pos + v_pos + v_new where status = 'waiting' and attempts > 0;
  end if;
end $$;

create or replace function public.auction_next() returns void language plpgsql security definer set search_path = '' as $$
declare v_next uuid;
begin
  perform public.auction_sync();
  select p.registration_id into v_next from public.auction_players p
    join public.registrations r on r.id = p.registration_id and r.registration_status = 'approved'
   where p.status = 'waiting' order by p.queue_pos, p.number limit 1;
  update public.auction_players set status = 'current' where registration_id = v_next;
  update public.auction_state set current_reg = v_next, bid = 0, lead_slot = null, bid_history = '[]',
         status = case when v_next is null then 'done' else status end where id = 1;
end $$;

create function public.auction_queue() returns jsonb language plpgsql security definer set search_path = '' as $$
begin
  if not public.is_hbpl_admin() then raise exception 'Only an admin can do this'; end if;
  perform 1 from public.auction_state where id = 1 for update;
  perform public.auction_sync();
  return coalesce((select jsonb_agg(jsonb_build_object('uid', r.application_no, 'name', r.player_name,
      'photo', r.player_photo_path, 'status', p.status, 'again', p.attempts > 0)
      order by array_position(array['current','waiting','unsold','sold'], p.status), p.queue_pos, p.number)
    from public.auction_players p join public.registrations r on r.id = p.registration_id
   where r.registration_status = 'approved' or p.status = 'sold'), '[]'::jsonb);
end $$;

create or replace function public.auction_admin(p_action text, p_version bigint default null, p_slot int default null, p_name text default null)
returns void language plpgsql security definer set search_path = '' as $$
declare s public.auction_state; p public.auction_players; e public.auction_events;
  v_amount int; v_spent int; v_count int; v_uid uuid := auth.uid();
  v_target uuid; v_list uuid[]; v_pos int; v_last jsonb;
begin
  if not public.is_hbpl_admin() then raise exception 'Only an admin can do this'; end if;
  select * into s from public.auction_state where id = 1 for update;
  if p_action in ('bid','less','clear','sold','unsold','undo','show','move') and p_version is distinct from s.version then
    raise exception 'Screen was out of date, please tap again';
  end if;
  if p_action in ('bid','less','clear','sold','unsold') and (s.status <> 'live' or s.current_reg is null) then
    raise exception 'The auction is not live';
  end if;

  if p_action = 'start' then
    if s.status <> 'ready' then raise exception 'The auction has already started'; end if;
    if not exists (select 1 from public.registrations where registration_status = 'approved') then
      raise exception 'There are no approved players'; end if;
    update public.auction_state set status = 'live' where id = 1;
    perform public.auction_next();
  elsif p_action = 'pause' and s.status = 'live' then
    update public.auction_state set status = 'paused' where id = 1;
  elsif p_action = 'resume' and s.status = 'paused' then
    update public.auction_state set status = 'live' where id = 1;
  elsif p_action = 'bid' then
    if not exists (select 1 from public.auction_teams where slot = p_slot) then raise exception 'Team not found'; end if;
    v_amount := case when s.lead_slot is null then 700 else s.bid + 100 end;
    select coalesce(sum(price),0), count(*) into v_spent, v_count from public.auction_sales where slot = p_slot;
    if v_count >= 11 then raise exception 'This team already has 11 players'; end if;
    if v_spent + v_amount > 28000 then raise exception 'This team does not have enough purse left'; end if;
    update public.auction_state set bid = v_amount, lead_slot = p_slot,
           bid_history = bid_history || jsonb_build_object('bid', s.bid, 'lead', s.lead_slot) where id = 1;
  elsif p_action = 'less' then
    v_last := s.bid_history->-1;
    if v_last is null then raise exception 'There is no bid to reduce'; end if;
    update public.auction_state set bid = (v_last->>'bid')::int, lead_slot = (v_last->>'lead')::int,
           bid_history = bid_history - (-1) where id = 1;
  elsif p_action = 'clear' then
    update public.auction_state set bid = 0, lead_slot = null, bid_history = '[]' where id = 1;
  elsif p_action in ('sold','unsold') then
    if p_action = 'sold' and s.lead_slot is null then raise exception 'Place a bid for a team first'; end if;
    select * into p from public.auction_players where registration_id = s.current_reg for update;
    insert into public.auction_events (actor, action, data) values (v_uid, p_action, jsonb_build_object(
      'reg', p.registration_id, 'attempts', p.attempts, 'queue_pos', p.queue_pos,
      'bid', s.bid, 'lead', s.lead_slot, 'history', s.bid_history));
    if p_action = 'sold' then
      insert into public.auction_sales (registration_id, slot, price, sold_by)
      values (p.registration_id, s.lead_slot, s.bid, v_uid);
      update public.auction_players set status = 'sold' where registration_id = p.registration_id;
    elsif p.attempts = 0 then
      update public.auction_players set status = 'waiting', attempts = 1,
             queue_pos = (select max(queue_pos) + 1 from public.auction_players)
       where registration_id = p.registration_id;
    else
      update public.auction_players set status = 'unsold' where registration_id = p.registration_id;
    end if;
    perform public.auction_next();
  elsif p_action = 'undo' then
    select * into e from public.auction_events where action in ('sold','unsold') and not undone order by id desc limit 1;
    if e.id is null then raise exception 'There is nothing to undo'; end if;
    update public.auction_players set status = 'waiting',
           queue_pos = (select min(queue_pos) - 1 from public.auction_players where status = 'waiting' or status = 'current')
     where status = 'current';
    delete from public.auction_sales where registration_id = (e.data->>'reg')::uuid;
    update public.auction_players set status = 'current', attempts = (e.data->>'attempts')::int,
           queue_pos = (e.data->>'queue_pos')::int where registration_id = (e.data->>'reg')::uuid;
    update public.auction_state set current_reg = (e.data->>'reg')::uuid, bid = (e.data->>'bid')::int,
           lead_slot = (e.data->>'lead')::int, bid_history = coalesce(e.data->'history', '[]'),
           status = case when status = 'paused' then 'paused' else 'live' end where id = 1;
    update public.auction_events set undone = true where id = e.id;
    insert into public.auction_events (actor, action, data) values (v_uid, 'undo', e.data);
  elsif p_action in ('show','move') then
    perform public.auction_sync();
    select x.registration_id into v_target from public.auction_players x
      join public.registrations r on r.id = x.registration_id and r.registration_status = 'approved'
     where r.application_no = p_name and x.status = 'waiting';
    if v_target is null then raise exception 'Only a waiting player can be chosen'; end if;
    if p_action = 'show' then
      if s.status not in ('live','paused') then raise exception 'Start the auction first'; end if;
      if s.lead_slot is not null then raise exception 'Clear the bid before changing the player'; end if;
      update public.auction_players set status = 'waiting',
             queue_pos = (select min(queue_pos) - 1 from public.auction_players where status = 'waiting')
       where status = 'current';
      update public.auction_players set status = 'current' where registration_id = v_target;
      update public.auction_state set current_reg = v_target, bid = 0, bid_history = '[]' where id = 1;
    else
      select array_agg(registration_id order by queue_pos, number) into v_list from public.auction_players
       where status = 'waiting' and registration_id <> v_target;
      v_list := coalesce(v_list, '{}');
      v_pos := greatest(1, least(coalesce(p_slot,1), cardinality(v_list) + 1));
      v_list := v_list[1:v_pos-1] || v_target || v_list[v_pos:];
      update public.auction_players set queue_pos = array_position(v_list, registration_id) where status = 'waiting';
    end if;
  elsif p_action = 'rename' then
    if length(btrim(coalesce(p_name,''))) not between 1 and 30 then raise exception 'The name must be 1 to 30 characters'; end if;
    if exists (select 1 from public.auction_teams where lower(name) = lower(btrim(p_name)) and slot <> p_slot) then
      raise exception 'Another team already has this name'; end if;
    update public.auction_teams set name = btrim(p_name) where slot = p_slot;
    if not found then raise exception 'Team not found'; end if;
  elsif p_action = 'reset' then
    if not exists (select 1 from public.profiles where id = v_uid and role = 'super_admin') then
      raise exception 'Only the super admin can reset'; end if;
    update public.auction_state set status = 'ready', current_reg = null, bid = 0, lead_slot = null, bid_history = '[]' where id = 1;
    delete from public.auction_sales where true;
    delete from public.auction_players where true;
    update public.auction_events set undone = true where true;
    insert into public.auction_events (actor, action) values (v_uid, 'reset');
  else
    raise exception 'This action is not possible right now';
  end if;
  update public.auction_state set version = version + 1, updated_at = now() where id = 1;
end $$;

revoke execute on function public.auction_sync() from public, anon, authenticated;
revoke execute on function public.auction_queue() from public, anon;
grant execute on function public.auction_queue() to authenticated;
