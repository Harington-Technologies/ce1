-- Base du classement partagé de ce1.harrypilot.fr
-- Inscription : prénom + nom + code à 4 chiffres (stocké chiffré). Pas d'e-mail.
create extension if not exists pgcrypto;

create table if not exists players(
  id uuid primary key default gen_random_uuid(),
  first_name text not null check (char_length(first_name) between 1 and 30),
  last_name  text not null check (char_length(last_name) between 1 and 30),
  pin_hash   text not null,
  created_at timestamptz not null default now()
);
create unique index if not exists players_name_uq on players (lower(first_name), lower(last_name));

create table if not exists scores(
  id bigserial primary key,
  player_id uuid not null references players(id) on delete cascade,
  day date not null default (now() at time zone 'Europe/Paris')::date,
  mode text not null,
  score int not null check (score >= 0),
  total int not null check (total > 0 and score <= total),
  ms int not null default 0,
  created_at timestamptz not null default now()
);
-- un seul essai qui compte par joueur et par jour pour le défi
create unique index if not exists scores_defi_once on scores (player_id, day) where mode = 'defi';

alter table players enable row level security;
alter table scores  enable row level security;
-- aucune politique : tout passe par les fonctions ci-dessous

create or replace function list_players() returns table(id uuid, first_name text, last_name text)
language sql security definer set search_path = public as $$
  select id, first_name, last_name from players order by lower(first_name), lower(last_name) $$;

create or replace function register_player(p_first text, p_last text, p_pin text) returns uuid
language plpgsql security definer set search_path = public, extensions as $$
declare new_id uuid;
begin
  if p_pin !~ '^[0-9]{4}$' then raise exception 'Le code doit avoir 4 chiffres'; end if;
  insert into players(first_name, last_name, pin_hash)
  values (trim(p_first), trim(p_last), crypt(p_pin, gen_salt('bf')))
  returning id into new_id;
  return new_id;
end $$;

create or replace function check_pin(p_id uuid, p_pin text) returns boolean
language sql security definer set search_path = public, extensions as $$
  select exists(select 1 from players where id = p_id and pin_hash = crypt(p_pin, pin_hash)) $$;

create or replace function submit_score(p_id uuid, p_pin text, p_mode text, p_score int, p_total int, p_ms int) returns boolean
language plpgsql security definer set search_path = public, extensions as $$
begin
  if not check_pin(p_id, p_pin) then raise exception 'Code faux'; end if;
  insert into scores(player_id, mode, score, total, ms) values (p_id, left(p_mode, 30), p_score, p_total, greatest(p_ms, 0))
  on conflict (player_id, day) where mode = 'defi' do nothing;
  return found;
end $$;

create or replace function leaderboard_day() returns table(player_id uuid, first_name text, last_name text, score int, total int, ms int)
language sql security definer set search_path = public as $$
  select s.player_id, p.first_name, p.last_name, s.score, s.total, s.ms
  from scores s join players p on p.id = s.player_id
  where s.mode = 'defi' and s.day = (now() at time zone 'Europe/Paris')::date
  order by s.score desc, s.ms asc limit 100 $$;

create or replace function leaderboard_all() returns table(player_id uuid, first_name text, last_name text, points bigint, days bigint)
language sql security definer set search_path = public as $$
  select s.player_id, p.first_name, p.last_name, sum(s.score) as points, count(*) as days
  from scores s join players p on p.id = s.player_id
  where s.mode = 'defi'
  group by s.player_id, p.first_name, p.last_name
  order by points desc, days asc limit 100 $$;

revoke all on players, scores from anon, authenticated;
grant execute on function list_players(), register_player(text,text,text), check_pin(uuid,text),
  submit_score(uuid,text,text,int,int,int), leaderboard_day(), leaderboard_all() to anon;
