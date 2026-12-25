-- =====================================================================
-- Watch Pulse — Supabase schema
-- Run once in Supabase: SQL Editor → New query → paste → Run.
-- Safe to re-run: it creates what's missing and replaces functions/views.
-- =====================================================================

-- ---------------------------------------------------------------------
-- Settings (one row): validity rules and scoring constants
-- ---------------------------------------------------------------------
create table if not exists public.settings (
  id                    boolean primary key default true check (id),
  min_runtime_pct       numeric not null default 80,   -- % of the video a session must cover
  min_face_pct          numeric not null default 70,   -- % of watched seconds with the face in view
  min_viewers_final     int     not null default 8,    -- fewer valid viewers = "provisional" score
  reacting_threshold    numeric not null default 0.3,  -- per-second reaction level counted as "reacting"
  consent_version       text    not null default 'v1'
);
insert into public.settings (id) values (true) on conflict do nothing;

-- ---------------------------------------------------------------------
-- Researchers: who can read everyone's data (dashboard)
-- ---------------------------------------------------------------------
create table if not exists public.researchers (
  user_id    uuid primary key references auth.users(id) on delete cascade,
  added_at   timestamptz not null default now()
);

create or replace function public.is_researcher()
returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.researchers where user_id = auth.uid());
$$;

-- ---------------------------------------------------------------------
-- Studies (optional grouping of sessions, e.g. "S01 Pilot")
-- ---------------------------------------------------------------------
create table if not exists public.studies (
  id          text primary key check (id ~ '^[A-Za-z0-9_-]{1,40}$'),
  name        text not null,
  status      text not null default 'active' check (status in ('active','closed')),
  created_at  timestamptz not null default now()
);

-- ---------------------------------------------------------------------
-- Contents: one row per YouTube video. The YouTube video ID IS the content ID.
-- ---------------------------------------------------------------------
create table if not exists public.contents (
  id          text primary key check (id ~ '^[A-Za-z0-9_-]{11}$'),
  title       text,
  channel     text,
  duration_s  numeric check (duration_s is null or duration_s > 0),
  active      boolean not null default true,
  first_seen  timestamptz not null default now(),
  updated_at  timestamptz not null default now()
);

-- ---------------------------------------------------------------------
-- Profiles: one per Google account. No names, no emails here.
-- Age bands follow BARC India's ranges, adults only (15–21 band starts at 18).
-- ---------------------------------------------------------------------
create table if not exists public.profiles (
  id               uuid primary key references auth.users(id) on delete cascade,
  age_band         text not null check (age_band in ('18-21','22-30','31-40','41-50','51-60','61+')),
  gender           text not null check (gender in ('male','female','non_binary_other','prefer_not_to_say')),
  is_adult         boolean not null check (is_adult),           -- confirmed 18 or older
  consent_version  text not null,
  consent_at       timestamptz not null default now(),
  created_at       timestamptz not null default now(),
  updated_at       timestamptz not null default now()
);

-- ---------------------------------------------------------------------
-- Sessions: one viewing of one content by one user
-- ---------------------------------------------------------------------
create table if not exists public.sessions (
  id                  uuid primary key,                          -- generated in the app (safe retries)
  user_id             uuid not null references auth.users(id) on delete cascade default auth.uid(),
  content_id          text not null references public.contents(id),
  study_id            text references public.studies(id),
  -- profile snapshot at viewing time, so later profile edits don't rewrite history
  age_band            text not null,
  gender              text not null,
  started_at          timestamptz not null default now(),
  ended_at            timestamptz,
  end_reason          text check (end_reason in ('video-ended','ended-by-viewer','abandoned')),
  app_version         text not null,
  scoring_version     text not null,
  reaction_weight     numeric,
  video_duration_s    numeric,
  device              jsonb,                                      -- browser, screen size; no identifiers
  calibration         jsonb,                                      -- neutral head pose / face baseline
  -- results (filled when the session ends)
  self_rating         smallint check (self_rating between 1 and 5),
  score               numeric check (score between 0 and 100),
  camera_score_1to5   numeric,
  attention_pct       numeric,
  reacting_pct        numeric,
  blank_face_pct      numeric,
  face_present_pct    numeric,
  runtime_watched_pct numeric,
  look_aways          int,
  pauses              int,
  left_video          int,
  face_out_of_frame   int,
  blinks_per_min      numeric,
  updated_at          timestamptz not null default now()
);
create index if not exists sessions_content_idx on public.sessions (content_id, started_at);
create index if not exists sessions_user_idx    on public.sessions (user_id, content_id, started_at);

-- ---------------------------------------------------------------------
-- Per-second signals, keyed by second of CONTENT time (t = 0..duration)
-- ---------------------------------------------------------------------
create table if not exists public.session_seconds (
  session_id  uuid not null references public.sessions(id) on delete cascade,
  t           int  not null check (t >= 0),
  n_samples   int  not null,          -- face readings in this second (~15)
  face        numeric not null,       -- share of readings with a face in view (0..1)
  attention   numeric not null,       -- 0..1
  smile       numeric not null,       -- peak in this second, above the viewer's neutral face (0..1)
  surprise    numeric not null,
  tension     numeric not null,
  eye_movement numeric not null,
  reaction    numeric,                -- smoothed reaction used for scoring (0..1)
  engagement  numeric,                -- attention × (base + weight × reaction) (0..1)
  primary key (session_id, t)
);

-- ---------------------------------------------------------------------
-- Events: pause, leave, face out of frame, end …
-- ---------------------------------------------------------------------
create table if not exists public.session_events (
  id          uuid primary key,
  session_id  uuid not null references public.sessions(id) on delete cascade,
  type        text not null check (type in ('start','pause','resume','leave','face_out','face_back','end')),
  video_t     numeric,
  at          timestamptz not null default now(),
  detail      jsonb
);
create index if not exists session_events_session_idx on public.session_events (session_id, at);

-- ---------------------------------------------------------------------
-- updated_at maintenance
-- ---------------------------------------------------------------------
create or replace function public.touch_updated_at() returns trigger language plpgsql as $$
begin new.updated_at := now(); return new; end $$;

drop trigger if exists profiles_touch on public.profiles;
create trigger profiles_touch before update on public.profiles for each row execute function public.touch_updated_at();
drop trigger if exists sessions_touch on public.sessions;
create trigger sessions_touch before update on public.sessions for each row execute function public.touch_updated_at();

-- A session's owner and content can never change after creation
create or replace function public.sessions_lock_keys() returns trigger language plpgsql as $$
begin
  if new.user_id <> old.user_id or new.content_id <> old.content_id or new.started_at <> old.started_at then
    raise exception 'user_id, content_id and started_at cannot be changed';
  end if;
  return new;
end $$;
drop trigger if exists sessions_lock on public.sessions;
create trigger sessions_lock before update on public.sessions for each row execute function public.sessions_lock_keys();

-- ---------------------------------------------------------------------
-- register_content: called by the app before each viewing.
-- Creates the content row the first time a YouTube ID is seen, and checks
-- that the video's length still matches (catches a re-uploaded/edited video).
-- Returns 'ok', 'inactive' or 'duration_mismatch'.
-- ---------------------------------------------------------------------
create or replace function public.register_content(p_id text, p_title text, p_channel text, p_duration numeric)
returns text language plpgsql security definer set search_path = public as $$
declare c public.contents;
begin
  if auth.uid() is null then raise exception 'not signed in'; end if;
  if p_id !~ '^[A-Za-z0-9_-]{11}$' then raise exception 'invalid YouTube video id'; end if;
  insert into public.contents (id, title, channel, duration_s)
  values (p_id, nullif(p_title,''), nullif(p_channel,''), p_duration)
  on conflict (id) do nothing;
  select * into c from public.contents where id = p_id;
  if not c.active then return 'inactive'; end if;
  if c.duration_s is null and p_duration is not null then
    update public.contents set duration_s = p_duration, updated_at = now() where id = p_id;
  elsif p_duration is not null and abs(c.duration_s - p_duration) > 2 then
    return 'duration_mismatch';
  end if;
  if coalesce(p_title,'') <> '' and c.title is distinct from p_title then
    update public.contents set title = p_title, channel = coalesce(nullif(p_channel,''), channel), updated_at = now() where id = p_id;
  end if;
  return 'ok';
end $$;

-- ---------------------------------------------------------------------
-- Row-level security
-- Participants: read/write only their own rows. Researchers: read everything.
-- ---------------------------------------------------------------------
alter table public.settings        enable row level security;
alter table public.researchers     enable row level security;
alter table public.studies         enable row level security;
alter table public.contents        enable row level security;
alter table public.profiles        enable row level security;
alter table public.sessions        enable row level security;
alter table public.session_seconds enable row level security;
alter table public.session_events  enable row level security;

drop policy if exists settings_read on public.settings;
create policy settings_read on public.settings for select to authenticated using (true);
drop policy if exists settings_write on public.settings;
create policy settings_write on public.settings for update to authenticated using (public.is_researcher()) with check (public.is_researcher());

drop policy if exists researchers_read on public.researchers;
create policy researchers_read on public.researchers for select to authenticated using (user_id = auth.uid() or public.is_researcher());

drop policy if exists studies_read on public.studies;
create policy studies_read on public.studies for select to authenticated using (true);
drop policy if exists studies_write on public.studies;
create policy studies_write on public.studies for all to authenticated using (public.is_researcher()) with check (public.is_researcher());

drop policy if exists contents_read on public.contents;
create policy contents_read on public.contents for select to authenticated using (true);
drop policy if exists contents_write on public.contents;
create policy contents_write on public.contents for update to authenticated using (public.is_researcher()) with check (public.is_researcher());

drop policy if exists profiles_own on public.profiles;
create policy profiles_own on public.profiles for all to authenticated
  using (id = auth.uid() or public.is_researcher()) with check (id = auth.uid());

drop policy if exists sessions_read on public.sessions;
create policy sessions_read on public.sessions for select to authenticated using (user_id = auth.uid() or public.is_researcher());
drop policy if exists sessions_insert on public.sessions;
create policy sessions_insert on public.sessions for insert to authenticated with check (user_id = auth.uid());
drop policy if exists sessions_update on public.sessions;
create policy sessions_update on public.sessions for update to authenticated using (user_id = auth.uid()) with check (user_id = auth.uid());

drop policy if exists seconds_read on public.session_seconds;
create policy seconds_read on public.session_seconds for select to authenticated
  using (public.is_researcher() or exists (select 1 from public.sessions s where s.id = session_id and s.user_id = auth.uid()));
drop policy if exists seconds_write on public.session_seconds;
create policy seconds_write on public.session_seconds for insert to authenticated
  with check (exists (select 1 from public.sessions s where s.id = session_id and s.user_id = auth.uid()));
drop policy if exists seconds_update on public.session_seconds;
create policy seconds_update on public.session_seconds for update to authenticated
  using (exists (select 1 from public.sessions s where s.id = session_id and s.user_id = auth.uid()))
  with check (exists (select 1 from public.sessions s where s.id = session_id and s.user_id = auth.uid()));

drop policy if exists events_read on public.session_events;
create policy events_read on public.session_events for select to authenticated
  using (public.is_researcher() or exists (select 1 from public.sessions s where s.id = session_id and s.user_id = auth.uid()));
drop policy if exists events_write on public.session_events;
create policy events_write on public.session_events for insert to authenticated
  with check (exists (select 1 from public.sessions s where s.id = session_id and s.user_id = auth.uid()));
drop policy if exists events_update on public.session_events;
create policy events_update on public.session_events for update to authenticated
  using (exists (select 1 from public.sessions s where s.id = session_id and s.user_id = auth.uid()))
  with check (exists (select 1 from public.sessions s where s.id = session_id and s.user_id = auth.uid()));

grant usage on schema public to anon, authenticated;
grant select on public.settings, public.researchers, public.studies, public.contents to authenticated;
grant update on public.settings, public.contents to authenticated;
grant insert, update, delete on public.studies to authenticated;
grant select, insert, update on public.profiles, public.sessions, public.session_seconds, public.session_events to authenticated;
revoke execute on function public.register_content(text,text,text,numeric) from public, anon;
grant execute on function public.register_content(text,text,text,numeric) to authenticated;
grant execute on function public.is_researcher() to authenticated;

-- ---------------------------------------------------------------------
-- Analysis views (security_invoker: they respect the rules above, so
-- researchers see everyone and participants see only themselves)
-- ---------------------------------------------------------------------

-- Every finished session, with validity and whether it was the viewer's first viewing of that content
create or replace view public.session_summary with (security_invoker = on) as
select s.*,
       row_number() over (partition by s.user_id, s.content_id order by s.started_at) as view_number,
       (s.ended_at is not null
        and s.score is not null
        and coalesce(s.runtime_watched_pct,0) >= st.min_runtime_pct
        and coalesce(s.face_present_pct,0)    >= st.min_face_pct) as is_valid
from public.sessions s cross join public.settings st;

-- Sessions that count towards scores: valid AND the viewer's first viewing of that content
create or replace view public.scored_sessions with (security_invoker = on) as
select * from public.session_summary where is_valid and view_number = 1;

-- One score per content, pooled across viewers
create or replace view public.content_scores with (security_invoker = on) as
select c.id as content_id, c.title, c.channel, c.duration_s,
       count(ss.id)                                                    as viewers,
       round(avg(ss.score)::numeric, 1)                                as mean_score,
       round((percentile_cont(0.5) within group (order by ss.score))::numeric, 1) as median_score,
       round(stddev_samp(ss.score)::numeric, 1)                        as sd_score,
       round((1.96 * stddev_samp(ss.score) / nullif(sqrt(count(ss.id)),0))::numeric, 1) as ci95_margin,
       round(avg(ss.self_rating)::numeric, 2)                          as mean_self_rating,
       round(avg(ss.camera_score_1to5)::numeric, 2)                    as mean_camera_1to5,
       round(corr(ss.score, ss.self_rating)::numeric, 2)               as rating_correlation,
       round(avg(ss.attention_pct)::numeric, 1)                        as mean_attention_pct,
       round(avg(ss.reacting_pct)::numeric, 1)                         as mean_reacting_pct,
       count(ss.id) < max(st.min_viewers_final)                        as provisional
from public.contents c
left join public.scored_sessions ss on ss.content_id = c.id
cross join public.settings st
group by c.id, c.title, c.channel, c.duration_s;

-- Same, split by age band and gender
create or replace view public.content_scores_by_segment with (security_invoker = on) as
select ss.content_id, ss.age_band, ss.gender,
       count(*)                                         as viewers,
       round(avg(ss.score)::numeric, 1)                 as mean_score,
       round(avg(ss.self_rating)::numeric, 2)           as mean_self_rating,
       round(avg(ss.attention_pct)::numeric, 1)         as mean_attention_pct,
       round(avg(ss.reacting_pct)::numeric, 1)          as mean_reacting_pct
from public.scored_sessions ss
group by ss.content_id, ss.age_band, ss.gender;

-- Audience curve: second-by-second engagement across viewers
create or replace view public.content_curve with (security_invoker = on) as
select ss.content_id, x.t,
       count(*)                                                     as viewers,
       round(avg(x.engagement)::numeric, 3)                         as mean_engagement,
       round(stddev_samp(x.engagement)::numeric, 3)                 as sd_engagement,
       round(avg(x.attention)::numeric, 3)                          as mean_attention,
       round(avg((x.reaction >= st.reacting_threshold)::int)::numeric, 3) as share_reacting,
       round(avg(x.smile)::numeric, 3)                              as mean_smile,
       round(avg(x.surprise)::numeric, 3)                           as mean_surprise,
       round(avg(x.tension)::numeric, 3)                            as mean_tension,
       round(avg(x.eye_movement)::numeric, 3)                       as mean_eye_movement
from public.scored_sessions ss
join public.session_seconds x on x.session_id = ss.id
cross join public.settings st
group by ss.content_id, x.t;

-- Audience curve by segment
create or replace view public.content_curve_by_segment with (security_invoker = on) as
select ss.content_id, ss.age_band, ss.gender, x.t,
       count(*)                               as viewers,
       round(avg(x.engagement)::numeric, 3)   as mean_engagement,
       round(avg(x.attention)::numeric, 3)    as mean_attention
from public.scored_sessions ss
join public.session_seconds x on x.session_id = ss.id
group by ss.content_id, ss.age_band, ss.gender, x.t;

-- Dashboard building block: per-second sums for every content × study × age band × gender cell.
-- Sums (not averages) so the dashboard can combine any filter selection exactly.
create or replace view public.curve_cells with (security_invoker = on) as
select ss.content_id, ss.study_id, ss.age_band, ss.gender, x.t,
       count(*)                                                        as n,
       sum(coalesce(x.engagement,0))                                   as s_eng,
       sum(coalesce(x.engagement,0)^2)                                 as s_eng2,
       sum(x.attention)                                                as s_att,
       sum((coalesce(x.reaction,0) >= st.reacting_threshold)::int)     as n_react,
       sum(x.smile)                                                    as s_smile,
       sum(x.surprise)                                                 as s_surprise,
       sum(x.tension)                                                  as s_tension,
       sum(x.eye_movement)                                             as s_eye
from public.scored_sessions ss
join public.session_seconds x on x.session_id = ss.id
cross join public.settings st
group by ss.content_id, ss.study_id, ss.age_band, ss.gender, x.t;

grant select on public.session_summary, public.scored_sessions, public.content_scores,
               public.content_scores_by_segment, public.content_curve, public.content_curve_by_segment, public.curve_cells
  to authenticated;
