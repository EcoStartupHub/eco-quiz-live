-- =====================================================================
-- ECO-QUIZ LIVE · Supabase sxemi
-- Supabase > SQL Editor-də bütöv faylı bir dəfə işə salın.
-- Fayl təkrar işə salına bilər (cədvəllər silinmir, funksiyalar yenilənir).
-- Cədvəllərə birbaşa giriş bağlıdır; bütün əməliyyatlar yalnız aşağıdakı
-- funksiyalar (RPC) vasitəsilə, kod/PIN yoxlanışı ilə həyata keçirilir.
-- =====================================================================

create table if not exists config(key text primary key, value text not null);
insert into config(key,value) values
  ('admin_pin','2222ceka'),
  ('question_time','60'),
  ('points','100')
on conflict (key) do nothing;

create table if not exists stages(
  seq int primary key,
  label text not null,
  mode text not null check (mode in ('team','individual')),
  online boolean not null,
  chat_default boolean not null,
  expected int not null,
  day_label text not null default '',
  host text not null default ''
);
insert into stages(seq,label,mode,online,chat_default,expected,day_label,host) values
  (1,'1/4 FINAL','team',true,true,8,'Həftənin 1-ci günü','Hacızadə Nəzrin'),
  (2,'1/2 FINAL','team',false,false,4,'Həftənin 1-ci günü','Rəhimov Murad'),
  (3,'BÖYÜK FİNAL','team',false,false,2,'Həftənin 3-cü günü','Rəhimov Murad'),
  (4,'FƏRDİ SUPERFİNAL','individual',false,false,2,'Həftənin 3-cü günü','Hacızadə Nəzrin')
on conflict (seq) do nothing;

create table if not exists teams(
  id bigserial primary key,
  name text not null unique,
  team_code text not null unique,
  created_at timestamptz not null default now()
);
create table if not exists players(
  id bigserial primary key,
  team_id bigint not null references teams(id) on delete cascade,
  name text not null,
  role text not null check (role in ('head','member')),
  code text not null unique,
  unique (team_id, role)
);
create table if not exists stage_participants(
  stage_seq int not null references stages(seq),
  subject_id bigint not null,           -- team_id (komanda mərhələləri) və ya player_id (fərdi)
  primary key (stage_seq, subject_id)
);
create table if not exists questions(
  stage_seq int not null references stages(seq),
  idx int not null,
  q text not null,
  o jsonb not null,
  a int not null,
  e text not null default '',
  primary key (stage_seq, idx)
);
create table if not exists game(
  id int primary key check (id = 1),
  stage_seq int not null default 1,
  current_index int not null default -1,
  started_at timestamptz,
  revealed boolean not null default false,
  finished boolean not null default false,
  test_mode boolean not null default false,
  display_mode text not null default 'normal',
  chat_on boolean                        -- null = mərhələnin susmaya görə qaydası
);
insert into game(id) values (1) on conflict (id) do nothing;

create table if not exists answers(
  stage_seq int not null,
  subject_id bigint not null,
  idx int not null,
  option int not null,                   -- -1 = cavab verilməyib
  correct boolean not null,
  elapsed_ms int not null,
  awarded boolean not null default false,
  answered_at timestamptz not null default now(),
  primary key (stage_seq, subject_id, idx)
);
create table if not exists suggestions(
  stage_seq int not null,
  team_id bigint not null,
  idx int not null,
  option int not null,
  updated_at timestamptz not null default now(),
  primary key (stage_seq, team_id, idx)
);
create table if not exists chat_messages(
  id bigserial primary key,
  stage_seq int not null,
  team_id bigint not null,
  sender text not null,
  role text not null,
  body text not null,
  created_at timestamptz not null default now()
);
create index if not exists chat_team_idx on chat_messages(team_id, stage_seq, id);
create table if not exists sessions(
  token uuid primary key default gen_random_uuid(),
  kind text not null check (kind in ('player','team','admin')),
  player_id bigint,
  team_id bigint,
  created_at timestamptz not null default now()
);
create table if not exists audit_events(
  id bigserial primary key,
  stage_seq int,
  event text not null,
  details text not null default '',
  created_at timestamptz not null default now()
);
create table if not exists login_attempts(
  id bigserial primary key,
  kind text not null,
  ok boolean not null,
  created_at timestamptz not null default now()
);

-- ---- Cədvəllərə birbaşa giriş bağlanır (RLS siyasəti yoxdur = rədd) ----
alter table config enable row level security;
alter table stages enable row level security;
alter table teams enable row level security;
alter table players enable row level security;
alter table stage_participants enable row level security;
alter table questions enable row level security;
alter table game enable row level security;
alter table answers enable row level security;
alter table suggestions enable row level security;
alter table chat_messages enable row level security;
alter table sessions enable row level security;
alter table audit_events enable row level security;
alter table login_attempts enable row level security;
revoke all on all tables in schema public from anon, authenticated;
revoke all on all sequences in schema public from anon, authenticated;

-- =====================================================================
-- Daxili köməkçi funksiyalar (anon üçün bağlıdır)
-- =====================================================================
create or replace function _qtime() returns int language sql stable security definer set search_path=public as
$$ select coalesce((select value::int from config where key='question_time'),60) $$;

create or replace function _points() returns int language sql stable security definer set search_path=public as
$$ select coalesce((select value::int from config where key='points'),100) $$;

create or replace function _remaining(g game) returns int language sql stable security definer set search_path=public as $$
  select case when g.current_index < 0 or g.started_at is null or g.revealed or g.finished then 0
    else greatest(0, ceil(_qtime() - extract(epoch from (clock_timestamp() - g.started_at)))::int) end
$$;

create or replace function _gen_code() returns text language plpgsql security definer set search_path=public as $$
declare alphabet text := 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789'; hex text; c text; i int;
begin
  loop
    hex := replace(gen_random_uuid()::text,'-','');
    c := '';
    for i in 0..5 loop
      c := c || substr(alphabet, (get_byte(decode(substr(hex, i*2+1, 2),'hex'),0) % 32) + 1, 1);
    end loop;
    exit when not exists(select 1 from players where code=c) and not exists(select 1 from teams where team_code=c);
  end loop;
  return c;
end $$;

create or replace function _throttled(p_kind text) returns boolean language sql stable security definer set search_path=public as
$$ select (select count(*) from login_attempts where kind=p_kind and not ok and created_at > now() - interval '10 minutes') >= (case when p_kind='admin' then 20 else 300 end) $$;

create or replace function _who(p_token uuid) returns jsonb language plpgsql stable security definer set search_path=public as $$
declare s sessions; p players; t teams;
begin
  if p_token is null then return null; end if;
  select * into s from sessions where token=p_token;
  if not found then return null; end if;
  if s.kind='admin' then return jsonb_build_object('kind','admin'); end if;
  if s.kind='player' then
    select * into p from players where id=s.player_id;
    if not found then return null; end if;
    select * into t from teams where id=p.team_id;
    return jsonb_build_object('kind','player','player_id',p.id,'team_id',t.id,'role',p.role,'name',p.name,'team_name',t.name);
  end if;
  select * into t from teams where id=s.team_id;
  if not found then return null; end if;
  return jsonb_build_object('kind','team','team_id',t.id,'role','head','name',t.name,'team_name',t.name);
end $$;

create or replace function _admin(p_token uuid) returns void language plpgsql stable security definer set search_path=public as $$
begin
  if coalesce(_who(p_token)->>'kind','') <> 'admin' then
    raise exception 'Admin icazəsi tələb olunur. Yenidən daxil olun.';
  end if;
end $$;

-- Cari mərhələdə şəxsin kimliyi və rolu
create or replace function _identity(p_who jsonb, st stages) returns jsonb language plpgsql stable security definer set search_path=public as $$
declare sid bigint; r text;
begin
  if p_who is null or p_who->>'kind'='admin' then return null; end if;
  if st.mode='individual' then
    if p_who->>'kind' <> 'player' then
      return jsonb_build_object('ok',false,'reason','Fərdi superfinal üçün şəxsi kodla daxil olun.');
    end if;
    sid := (p_who->>'player_id')::bigint; r := 'solo';
  else
    if st.online and p_who->>'kind' <> 'player' then
      return jsonb_build_object('ok',false,'reason','Bu onlayn mərhələdir, şəxsi kodunuzla daxil olun.');
    end if;
    sid := (p_who->>'team_id')::bigint; r := p_who->>'role';
  end if;
  if not exists(select 1 from stage_participants where stage_seq=st.seq and subject_id=sid) then
    return jsonb_build_object('ok',false,'reason','Siz bu mərhələdə iştirak etmirsiniz.');
  end if;
  return jsonb_build_object('ok',true,'subject_id',sid,'role',r);
end $$;

create or replace function _chat_on(g game, st stages) returns boolean language sql stable security definer set search_path=public as
$$ select st.mode='team' and coalesce(g.chat_on, st.chat_default) $$;

-- Reytinq: xal, sonra bütün suallara sərf olunan kumulyativ vaxt (azı yaxşıdır)
create or replace function _board(p_seq int) returns jsonb language plpgsql stable security definer set search_path=public as $$
declare st stages; pts int := _points(); res jsonb;
begin
  select * into st from stages where seq=p_seq;
  if st.mode='team' then
    select coalesce(jsonb_agg(jsonb_build_object('id',id,'name',name,'member1',m1,'member2',m2,'score',score,'correct_ms',ms,'correct_count',cc,'rank',rnk) order by rnk),'[]'::jsonb)
    into res from (
      select t.id, t.name,
        coalesce((select pl.name from players pl where pl.team_id=t.id and pl.role='head'),'') as m1,
        coalesce((select pl.name from players pl where pl.team_id=t.id and pl.role='member'),'') as m2,
        coalesce(sum(case when a.awarded and a.correct then pts else 0 end),0)::int as score,
        coalesce(sum(case when a.awarded then a.elapsed_ms else 0 end),0)::bigint as ms,
        (count(*) filter (where a.awarded and a.correct))::int as cc,
        row_number() over (order by coalesce(sum(case when a.awarded and a.correct then pts else 0 end),0) desc,
                                     coalesce(sum(case when a.awarded then a.elapsed_ms else 0 end),0) asc, lower(t.name)) as rnk
      from stage_participants sp
      join teams t on t.id=sp.subject_id
      left join answers a on a.stage_seq=sp.stage_seq and a.subject_id=sp.subject_id
      where sp.stage_seq=p_seq
      group by t.id, t.name) x;
  else
    select coalesce(jsonb_agg(jsonb_build_object('id',id,'name',name,'team_name',tn,'score',score,'correct_ms',ms,'correct_count',cc,'rank',rnk) order by rnk),'[]'::jsonb)
    into res from (
      select p.id, p.name, t.name as tn,
        coalesce(sum(case when a.awarded and a.correct then pts else 0 end),0)::int as score,
        coalesce(sum(case when a.awarded then a.elapsed_ms else 0 end),0)::bigint as ms,
        (count(*) filter (where a.awarded and a.correct))::int as cc,
        row_number() over (order by coalesce(sum(case when a.awarded and a.correct then pts else 0 end),0) desc,
                                     coalesce(sum(case when a.awarded then a.elapsed_ms else 0 end),0) asc, lower(p.name)) as rnk
      from stage_participants sp
      join players p on p.id=sp.subject_id
      join teams t on t.id=p.team_id
      left join answers a on a.stage_seq=sp.stage_seq and a.subject_id=sp.subject_id
      where sp.stage_seq=p_seq
      group by p.id, p.name, t.name) x;
  end if;
  return res;
end $$;

-- Növbəti mərhələ üçün avtomatik iştirakçı siyahısı
create or replace function _auto_ids(p_seq int) returns bigint[] language plpgsql stable security definer set search_path=public as $$
declare res bigint[]; prev jsonb; champ bigint;
begin
  if p_seq = 1 then
    return array(select id from teams order by id);
  elsif p_seq in (2,3) then
    prev := _board(p_seq-1);
    select array_agg((e->>'id')::bigint order by ord) into res
      from jsonb_array_elements(prev) with ordinality as t(e,ord)
      where ord <= (select expected from stages where seq=p_seq);
    return coalesce(res,'{}');
  else
    prev := _board(3);
    if jsonb_array_length(prev)=0 then return '{}'; end if;
    champ := (prev->0->>'id')::bigint;
    return array(select id from players where team_id=champ order by role);
  end if;
end $$;

-- =====================================================================
-- İştirakçı / proyektor API
-- =====================================================================
create or replace function login(p_code text) returns jsonb language plpgsql security definer set search_path=public as $$
declare c text := upper(regexp_replace(coalesce(p_code,''),'\s','','g')); p players; t teams; tok uuid;
begin
  if _throttled('code') then
    return jsonb_build_object('ok',false,'message','Çox sayda uğursuz cəhd. 10 dəqiqə sonra yenidən yoxlayın.');
  end if;
  delete from sessions where created_at < now() - interval '3 days';
  select * into p from players where code=c;
  if found then
    insert into sessions(kind,player_id) values('player',p.id) returning token into tok;
    insert into login_attempts(kind,ok) values('code',true);
    select * into t from teams where id=p.team_id;
    return jsonb_build_object('ok',true,'token',tok,'kind','player','name',p.name,'team_name',t.name,'role',p.role);
  end if;
  select * into t from teams where team_code=c;
  if found then
    insert into sessions(kind,team_id) values('team',t.id) returning token into tok;
    insert into login_attempts(kind,ok) values('code',true);
    return jsonb_build_object('ok',true,'token',tok,'kind','team','name',t.name,'team_name',t.name,'role','head');
  end if;
  insert into login_attempts(kind,ok) values('code',false);
  return jsonb_build_object('ok',false,'message','Kod yanlışdır.');
end $$;

create or replace function get_state(p_token uuid default null) returns jsonb language plpgsql stable security definer set search_path=public as $$
declare
  g game; st stages; w jsonb; ident jsonb; c jsonb := null; qr questions; total int;
  res jsonb; rem int; my_ans answers; sug int; chat jsonb := '[]'::jsonb; chat_enabled boolean;
  tid bigint; members jsonb; answered_cnt int; part_cnt int; idn jsonb := null;
begin
  select * into g from game where id=1;
  select * into st from stages where seq=g.stage_seq;
  rem := _remaining(g);
  select count(*) into total from questions where stage_seq=st.seq;
  if g.current_index >= 0 then
    select * into qr from questions where stage_seq=st.seq and idx=g.current_index;
    if found then
      c := jsonb_build_object('number',g.current_index+1,'total',total,'q',qr.q,'o',qr.o,'revealed',g.revealed);
      if g.revealed then c := c || jsonb_build_object('answer',qr.a,'explanation',qr.e); end if;
    end if;
  end if;
  chat_enabled := _chat_on(g, st);
  select count(*) into part_cnt from stage_participants where stage_seq=st.seq;
  select count(*) into answered_cnt from answers where stage_seq=st.seq and idx=g.current_index and option >= 0;

  res := jsonb_build_object(
    'stage', jsonb_build_object('seq',st.seq,'label',st.label,'mode',st.mode,'online',st.online,'day',st.day_label,'host',st.host),
    'running', (g.current_index >= 0 and not g.finished),
    'finished', g.finished,
    'test_mode', g.test_mode,
    'display_mode', g.display_mode,
    'remaining', rem,
    'qtime', _qtime(),
    'current', c,
    'leaderboard', _board(st.seq),
    'participants', part_cnt,
    'answered_count', answered_cnt,
    'chat_on', chat_enabled,
    'session_valid', true
  );

  if p_token is not null then
    w := _who(p_token);
    if w is null then
      res := res || jsonb_build_object('session_valid', false);
    elsif w->>'kind' <> 'admin' then
      ident := _identity(w, st);
      tid := (w->>'team_id')::bigint;
      select coalesce(jsonb_agg(jsonb_build_object('name',name,'role',role) order by role),'[]'::jsonb) into members from players where team_id=tid;
      idn := jsonb_build_object('name',w->>'name','team_name',w->>'team_name','role',case when st.mode='individual' then 'solo' else w->>'role' end,
                               'kind',w->>'kind','ok',coalesce((ident->>'ok')::boolean,false),'reason',ident->>'reason','members',members);
      if (ident->>'ok')::boolean and g.current_index >= 0 then
        select * into my_ans from answers where stage_seq=st.seq and subject_id=(ident->>'subject_id')::bigint and idx=g.current_index;
        if found then
          idn := idn || jsonb_build_object('answered', my_ans.option >= 0 or my_ans.awarded,
                                            'selected_option', case when my_ans.option >= 0 then to_jsonb(my_ans.option) else 'null'::jsonb end);
        end if;
        if st.mode='team' then
          select option into sug from suggestions where stage_seq=st.seq and team_id=tid and idx=g.current_index;
          if found then idn := idn || jsonb_build_object('suggestion', sug); end if;
        end if;
      end if;
      if (ident->>'ok')::boolean and st.mode='team' and chat_enabled then
        select coalesce(jsonb_agg(jsonb_build_object('id',id,'sender',sender,'role',role,'body',body,'at',created_at) order by id),'[]'::jsonb) into chat
          from (select * from chat_messages where team_id=tid and stage_seq=st.seq order by id desc limit 100) m;
      end if;
      res := res || jsonb_build_object('identity', idn, 'chat', chat);
    end if;
  end if;
  return res;
end $$;

create or replace function submit_answer(p_token uuid, p_option int) returns jsonb language plpgsql security definer set search_path=public as $$
declare g game; st stages; w jsonb; ident jsonb; qr questions; el int;
begin
  if p_option is null or p_option not between 0 and 3 then raise exception 'Cavab düzgün deyil.'; end if;
  select * into g from game where id=1 for update;
  select * into st from stages where seq=g.stage_seq;
  w := _who(p_token);
  if w is null then raise exception 'Əvvəlcə kodla daxil olun.'; end if;
  ident := _identity(w, st);
  if ident is null or not (ident->>'ok')::boolean then raise exception '%', coalesce(ident->>'reason','İcazə yoxdur.'); end if;
  if ident->>'role' not in ('head','solo') then raise exception 'Cavabı yalnız baş üzv göndərə bilər. Tövsiyənizi seçin.'; end if;
  if g.current_index < 0 or g.finished or g.revealed or _remaining(g) <= 0 then raise exception 'Cavab vaxtı bitib.'; end if;
  select * into qr from questions where stage_seq=st.seq and idx=g.current_index;
  el := least(_qtime()*1000, floor(extract(epoch from (clock_timestamp()-g.started_at))*1000)::int);
  begin
    insert into answers(stage_seq,subject_id,idx,option,correct,elapsed_ms)
      values (st.seq,(ident->>'subject_id')::bigint,g.current_index,p_option,(p_option=qr.a),el);
  exception when unique_violation then
    raise exception 'Bu suala artıq cavab verilib.';
  end;
  return jsonb_build_object('ok',true,'message','Cavab qeydə alındı. Nəticə cavab açıqlananda hesablanacaq.');
end $$;

-- Adi üzv baş üzvə tövsiyə seçir (p_option = -1 tövsiyəni silir)
create or replace function suggest(p_token uuid, p_option int) returns jsonb language plpgsql security definer set search_path=public as $$
declare g game; st stages; w jsonb; ident jsonb; tid bigint;
begin
  select * into g from game where id=1;
  select * into st from stages where seq=g.stage_seq;
  w := _who(p_token);
  if w is null then raise exception 'Əvvəlcə kodla daxil olun.'; end if;
  ident := _identity(w, st);
  if ident is null or not (ident->>'ok')::boolean then raise exception '%', coalesce(ident->>'reason','İcazə yoxdur.'); end if;
  if ident->>'role' <> 'member' then raise exception 'Tövsiyəni yalnız adi üzv seçə bilər.'; end if;
  if g.current_index < 0 or g.finished or g.revealed or _remaining(g) <= 0 then raise exception 'Cavab vaxtı bitib.'; end if;
  tid := (w->>'team_id')::bigint;
  if exists(select 1 from answers where stage_seq=st.seq and subject_id=tid and idx=g.current_index and (option>=0)) then
    raise exception 'Komanda artıq cavabı təsdiqləyib.';
  end if;
  if p_option = -1 then
    delete from suggestions where stage_seq=st.seq and team_id=tid and idx=g.current_index;
  elsif p_option between 0 and 3 then
    insert into suggestions(stage_seq,team_id,idx,option) values (st.seq,tid,g.current_index,p_option)
      on conflict (stage_seq,team_id,idx) do update set option=excluded.option, updated_at=now();
  else
    raise exception 'Variant düzgün deyil.';
  end if;
  return jsonb_build_object('ok',true);
end $$;

create or replace function send_chat(p_token uuid, p_body text) returns jsonb language plpgsql security definer set search_path=public as $$
declare g game; st stages; w jsonb; ident jsonb; b text := btrim(coalesce(p_body,''));
begin
  select * into g from game where id=1;
  select * into st from stages where seq=g.stage_seq;
  w := _who(p_token);
  if w is null then raise exception 'Əvvəlcə kodla daxil olun.'; end if;
  ident := _identity(w, st);
  if ident is null or not (ident->>'ok')::boolean then raise exception '%', coalesce(ident->>'reason','İcazə yoxdur.'); end if;
  if not _chat_on(g, st) then raise exception 'Bu mərhələdə çat bağlıdır.'; end if;
  if length(b) < 1 or length(b) > 500 then raise exception 'Mesaj 1–500 simvol olmalıdır.'; end if;
  insert into chat_messages(stage_seq,team_id,sender,role,body)
    values (st.seq,(w->>'team_id')::bigint, w->>'name', case when w->>'kind'='team' then 'team' else w->>'role' end, b);
  return jsonb_build_object('ok',true);
end $$;

-- =====================================================================
-- Admin API
-- =====================================================================
create or replace function admin_login(p_pin text) returns jsonb language plpgsql security definer set search_path=public as $$
declare real_pin text; tok uuid;
begin
  if _throttled('admin') then
    return jsonb_build_object('ok',false,'message','Çox sayda uğursuz cəhd. 10 dəqiqə sonra yenidən yoxlayın.');
  end if;
  select value into real_pin from config where key='admin_pin';
  if real_pin is null or real_pin = 'CHANGE_ME_BEFORE_USE' then
    return jsonb_build_object('ok',false,'message','Admin PIN təyin olunmayıb. Supabase-də config cədvəlində admin_pin dəyərini dəyişin.');
  end if;
  if coalesce(p_pin,'') <> real_pin then
    insert into login_attempts(kind,ok) values('admin',false);
    return jsonb_build_object('ok',false,'message','PIN yanlışdır.');
  end if;
  insert into sessions(kind) values('admin') returning token into tok;
  insert into login_attempts(kind,ok) values('admin',true);
  return jsonb_build_object('ok',true,'token',tok);
end $$;

create or replace function admin_state(p_token uuid) returns jsonb language plpgsql stable security definer set search_path=public as $$
declare g game; st stages; res jsonb;
begin
  perform _admin(p_token);
  res := get_state(null);
  select * into g from game where id=1;
  select * into st from stages where seq=g.stage_seq;
  res := res || jsonb_build_object(
    'stages', (select jsonb_agg(to_jsonb(s) order by seq) from stages s),
    'teams', (select coalesce(jsonb_agg(jsonb_build_object('id',t.id,'name',t.name,'team_code',t.team_code,
        'players',(select coalesce(jsonb_agg(jsonb_build_object('id',p.id,'name',p.name,'role',p.role,'code',p.code) order by p.role),'[]'::jsonb) from players p where p.team_id=t.id)) order by t.id),'[]'::jsonb) from teams t),
    'participant_ids', (select coalesce(jsonb_object_agg(seq::text, ids),'{}'::jsonb) from (select stage_seq as seq, jsonb_agg(subject_id order by subject_id) as ids from stage_participants group by stage_seq) z),
    'boards', jsonb_build_object('1',_board(1),'2',_board(2),'3',_board(3),'4',_board(4)),
    'chat_default', st.chat_default,
    'chat_override', to_jsonb(g.chat_on),
    'audit', (select coalesce(jsonb_agg(jsonb_build_object('stage',stage_seq,'event',event,'details',details,'at',created_at) order by id desc),'[]'::jsonb) from (select * from audit_events order by id desc limit 25) a)
  );
  return res;
end $$;

create or replace function admin_add_team(p_token uuid, p_name text, p_head text, p_member text) returns jsonb language plpgsql security definer set search_path=public as $$
declare n text := btrim(regexp_replace(coalesce(p_name,''),'\s+',' ','g')); h text := btrim(regexp_replace(coalesce(p_head,''),'\s+',' ','g')); m text := btrim(regexp_replace(coalesce(p_member,''),'\s+',' ','g')); tid bigint;
begin
  perform _admin(p_token);
  if length(n) < 2 or length(n) > 30 or h = '' or m = '' or lower(h)=lower(m) then
    raise exception 'Komanda adı (2–30 simvol) və iki fərqli iştirakçının adı tələb olunur.';
  end if;
  begin
    insert into teams(name,team_code) values (n,_gen_code()) returning id into tid;
  exception when unique_violation then raise exception 'Bu adda komanda artıq var.';
  end;
  insert into players(team_id,name,role,code) values (tid,h,'head',_gen_code());
  insert into players(team_id,name,role,code) values (tid,m,'member',_gen_code());
  insert into audit_events(event,details) values ('TEAM_ADDED', n);
  return jsonb_build_object('ok',true,'team_id',tid);
end $$;

create or replace function admin_update_team(p_token uuid, p_team_id bigint, p_name text, p_head text, p_member text) returns jsonb language plpgsql security definer set search_path=public as $$
declare n text := btrim(regexp_replace(coalesce(p_name,''),'\s+',' ','g')); h text := btrim(regexp_replace(coalesce(p_head,''),'\s+',' ','g')); m text := btrim(regexp_replace(coalesce(p_member,''),'\s+',' ','g'));
begin
  perform _admin(p_token);
  if length(n) < 2 or length(n) > 30 or h = '' or m = '' or lower(h)=lower(m) then
    raise exception 'Komanda adı (2–30 simvol) və iki fərqli iştirakçının adı tələb olunur.';
  end if;
  begin
    update teams set name=n where id=p_team_id;
  exception when unique_violation then raise exception 'Bu adda komanda artıq var.';
  end;
  update players set name=h where team_id=p_team_id and role='head';
  update players set name=m where team_id=p_team_id and role='member';
  return jsonb_build_object('ok',true);
end $$;

create or replace function admin_delete_team(p_token uuid, p_team_id bigint) returns jsonb language plpgsql security definer set search_path=public as $$
declare g game; pids bigint[];
begin
  perform _admin(p_token);
  select * into g from game where id=1;
  select array_agg(id) into pids from players where team_id=p_team_id;
  if g.current_index >= 0 and not g.finished and exists(
       select 1 from stage_participants where stage_seq=g.stage_seq and (subject_id=p_team_id or subject_id = any(coalesce(pids,'{}')))) then
    raise exception 'Bu komanda hazırda gedən mərhələdə iştirak edir, silmək olmaz.';
  end if;
  delete from stage_participants where subject_id = p_team_id and stage_seq in (1,2,3);
  delete from stage_participants where subject_id = any(coalesce(pids,'{}')) and stage_seq = 4;
  delete from answers where (subject_id = p_team_id and stage_seq in (1,2,3)) or (subject_id = any(coalesce(pids,'{}')) and stage_seq = 4);
  delete from suggestions where team_id=p_team_id;
  delete from chat_messages where team_id=p_team_id;
  delete from sessions where team_id=p_team_id or player_id = any(coalesce(pids,'{}'));
  delete from teams where id=p_team_id;
  return jsonb_build_object('ok',true);
end $$;

create or replace function admin_regen_codes(p_token uuid, p_team_id bigint) returns jsonb language plpgsql security definer set search_path=public as $$
declare pr players;
begin
  perform _admin(p_token);
  update teams set team_code=_gen_code() where id=p_team_id;
  for pr in select * from players where team_id=p_team_id loop
    update players set code=_gen_code() where id=pr.id;
  end loop;
  delete from sessions where team_id=p_team_id or player_id in (select id from players where team_id=p_team_id);
  return jsonb_build_object('ok',true);
end $$;

-- İstənilən mərhələyə keçid. p_ids boşdursa avtomatik seçilir
-- (1: bütün komandalar; 2: 1/4-in ilk 4-ü; 3: 1/2-nin ilk 2-si; 4: çempion komandanın 2 üzvü).
-- Həmin mərhələnin əvvəlki cavabları, tövsiyələri silinir (təzə başlanğıc).
create or replace function admin_set_stage(p_token uuid, p_seq int, p_ids bigint[] default null) returns jsonb language plpgsql security definer set search_path=public as $$
declare st stages; ids bigint[]; bad int;
begin
  perform _admin(p_token);
  select * into st from stages where seq=p_seq;
  if not found then raise exception 'Belə mərhələ yoxdur.'; end if;
  if p_ids is null or cardinality(p_ids)=0 then
    ids := _auto_ids(p_seq);
    if cardinality(ids)=0 then raise exception 'Əvvəlki mərhələnin nəticəsi yoxdur. İştirakçıları əl ilə seçin.'; end if;
  else
    select array_agg(distinct x) into ids from unnest(p_ids) x;
  end if;
  if st.mode='team' then
    select count(*) into bad from unnest(ids) x where not exists(select 1 from teams where id=x);
  else
    select count(*) into bad from unnest(ids) x where not exists(select 1 from players where id=x);
  end if;
  if bad > 0 then raise exception 'Siyahıda mövcud olmayan iştirakçı var.'; end if;
  delete from answers where stage_seq=p_seq;
  delete from suggestions where stage_seq=p_seq;
  delete from stage_participants where stage_seq=p_seq;
  insert into stage_participants(stage_seq,subject_id) select p_seq, x from unnest(ids) x;
  update game set stage_seq=p_seq, current_index=-1, started_at=null, revealed=false, finished=false,
                  test_mode=false, display_mode='normal', chat_on=null where id=1;
  insert into audit_events(stage_seq,event,details) values (p_seq,'STAGE_SET', st.label||' | '||st.day_label||' | Aparıcı: '||st.host||' | iştirakçı: '||cardinality(ids));
  return jsonb_build_object('ok',true,'count',cardinality(ids));
end $$;

create or replace function admin_advance(p_token uuid) returns jsonb language plpgsql security definer set search_path=public as $$
declare g game;
begin
  perform _admin(p_token);
  select * into g from game where id=1;
  if not g.finished then raise exception 'Əvvəlcə cari mərhələnin bütün suallarını tamamlayın.'; end if;
  if g.stage_seq >= 4 then raise exception 'Turnir artıq tamamlanıb.'; end if;
  return admin_set_stage(p_token, g.stage_seq+1, null);
end $$;

create or replace function admin_start(p_token uuid, p_test boolean default false) returns jsonb language plpgsql security definer set search_path=public as $$
declare g game; st stages; n int; use_test boolean;
begin
  perform _admin(p_token);
  select * into g from game where id=1 for update;
  select * into st from stages where seq=g.stage_seq;
  if g.current_index >= 0 or g.finished then raise exception 'Mərhələ artıq başlayıb və ya bitib.'; end if;
  use_test := coalesce(p_test,false) or g.test_mode;
  select count(*) into n from stage_participants where stage_seq=st.seq;
  if n < 1 then raise exception 'Bu mərhələdə iştirakçı yoxdur.'; end if;
  if not use_test and n <> st.expected then
    raise exception '% başlamaq üçün % iştirakçı lazımdır. Hazırda % var.', st.label, st.expected, n;
  end if;
  update game set current_index=0, started_at=clock_timestamp(), revealed=false, finished=false, test_mode=use_test, display_mode='normal' where id=1;
  insert into audit_events(stage_seq,event,details) values (st.seq,'STAGE_STARTED', st.label||case when use_test then ' [TEST]' else '' end);
  return jsonb_build_object('ok',true,'message', st.label||' başladı'||case when use_test then ' [TEST]' else '' end);
end $$;

create or replace function admin_set_test(p_token uuid, p_on boolean) returns jsonb language plpgsql security definer set search_path=public as $$
declare g game;
begin
  perform _admin(p_token);
  select * into g from game where id=1;
  if g.current_index >= 0 then raise exception 'Test rejimi yalnız mərhələ başlamazdan əvvəl dəyişdirilir.'; end if;
  update game set test_mode=coalesce(p_on,false) where id=1;
  return jsonb_build_object('ok',true);
end $$;

create or replace function admin_reveal(p_token uuid) returns jsonb language plpgsql security definer set search_path=public as $$
declare g game; st stages; pending int;
begin
  perform _admin(p_token);
  select * into g from game where id=1 for update;
  select * into st from stages where seq=g.stage_seq;
  if g.current_index < 0 or g.finished or g.revealed then raise exception 'Açıqlanacaq cavab yoxdur.'; end if;
  if _remaining(g) > 0 then
    select count(*) into pending from stage_participants sp
      where sp.stage_seq=st.seq and not exists(select 1 from answers a where a.stage_seq=st.seq and a.subject_id=sp.subject_id and a.idx=g.current_index);
    if pending > 0 then raise exception 'Hələ cavab verməyən iştirakçılar var. Hamısı cavab verənədək və ya vaxt bitənədək gözləyin.'; end if;
  end if;
  -- cavab verməyənlərə tam sual vaxtı hesablanır (ssenari qaydası)
  insert into answers(stage_seq,subject_id,idx,option,correct,elapsed_ms,awarded)
    select st.seq, sp.subject_id, g.current_index, -1, false, _qtime()*1000, true
    from stage_participants sp where sp.stage_seq=st.seq
    on conflict (stage_seq,subject_id,idx) do nothing;
  update answers set awarded=true where stage_seq=st.seq and idx=g.current_index;
  update game set revealed=true where id=1;
  insert into audit_events(stage_seq,event,details) values (st.seq,'ANSWER_REVEALED','Sual '||(g.current_index+1));
  return jsonb_build_object('ok',true,'message','Cavab açıqlandı, xallar yeniləndi.');
end $$;

create or replace function admin_next(p_token uuid) returns jsonb language plpgsql security definer set search_path=public as $$
declare g game; st stages; total int;
begin
  perform _admin(p_token);
  select * into g from game where id=1 for update;
  select * into st from stages where seq=g.stage_seq;
  if g.current_index < 0 or g.finished or not g.revealed then raise exception 'Əvvəlcə cavabı açıqlayın.'; end if;
  select count(*) into total from questions where stage_seq=st.seq;
  if g.current_index + 1 >= total then
    update game set finished=true where id=1;
    insert into audit_events(stage_seq,event,details) values (st.seq,'STAGE_COMPLETED',st.label);
    return jsonb_build_object('ok',true,'message','Mərhələ tamamlandı.');
  end if;
  update game set current_index=g.current_index+1, started_at=clock_timestamp(), revealed=false where id=1;
  return jsonb_build_object('ok',true,'message','Növbəti sual başladı.');
end $$;

create or replace function admin_display_mode(p_token uuid, p_mode text) returns jsonb language plpgsql security definer set search_path=public as $$
begin
  perform _admin(p_token);
  if p_mode not in ('normal','poster','break','leaderboard') then raise exception 'Yanlış ekran rejimi.'; end if;
  update game set display_mode=p_mode where id=1;
  return jsonb_build_object('ok',true);
end $$;

-- p_on: true/false = məcburi aç/bağla, null = mərhələnin susmaya görə qaydası
create or replace function admin_set_chat(p_token uuid, p_on boolean) returns jsonb language plpgsql security definer set search_path=public as $$
begin
  perform _admin(p_token);
  update game set chat_on=p_on where id=1;
  return jsonb_build_object('ok',true);
end $$;

create or replace function admin_chat_log(p_token uuid, p_team_id bigint) returns jsonb language plpgsql stable security definer set search_path=public as $$
begin
  perform _admin(p_token);
  return jsonb_build_object(
    'messages', (select coalesce(jsonb_agg(jsonb_build_object('stage',stage_seq,'sender',sender,'role',role,'body',body,'at',created_at) order by id),'[]'::jsonb) from chat_messages where team_id=p_team_id),
    'suggestions', (select coalesce(jsonb_agg(jsonb_build_object('stage',stage_seq,'question',idx+1,'option',option,'at',updated_at) order by stage_seq, idx),'[]'::jsonb) from suggestions where team_id=p_team_id)
  );
end $$;

create or replace function admin_export(p_token uuid) returns jsonb language plpgsql stable security definer set search_path=public as $$
begin
  perform _admin(p_token);
  return jsonb_build_object(
    'stages', (select jsonb_agg(to_jsonb(s) order by seq) from stages s),
    'boards', jsonb_build_object('1',_board(1),'2',_board(2),'3',_board(3),'4',_board(4)),
    'details', (select coalesce(jsonb_agg(jsonb_build_object(
        'stage_seq',sp.stage_seq,
        'name', case when s.mode='team' then t.name else p.name end,
        'team_name', case when s.mode='team' then t.name else t2.name end,
        'member1', case when s.mode='team' then (select pl.name from players pl where pl.team_id=t.id and pl.role='head') else null end,
        'member2', case when s.mode='team' then (select pl.name from players pl where pl.team_id=t.id and pl.role='member') else null end,
        'number', qu.idx+1, 'question', qu.q,
        'selected', case when a.option >= 0 then qu.o->>a.option else null end,
        'selected_letter', case when a.option >= 0 then chr(65+a.option) else null end,
        'correct_text', qu.o->>qu.a, 'correct_letter', chr(65+qu.a),
        'is_correct', a.correct, 'answered', coalesce(a.option >= 0,false),
        'elapsed_ms', a.elapsed_ms, 'awarded', coalesce(a.awarded,false)
      ) order by sp.stage_seq, sp.subject_id, qu.idx),'[]'::jsonb)
      from stage_participants sp
      join stages s on s.seq=sp.stage_seq
      join questions qu on qu.stage_seq=sp.stage_seq
      left join answers a on a.stage_seq=sp.stage_seq and a.subject_id=sp.subject_id and a.idx=qu.idx
      left join teams t on s.mode='team' and t.id=sp.subject_id
      left join players p on s.mode='individual' and p.id=sp.subject_id
      left join teams t2 on t2.id=p.team_id
      where exists(select 1 from answers x where x.stage_seq=qu.stage_seq and x.idx=qu.idx)),
    'points', _points()
  );
end $$;

-- p_wipe_teams=true olarsa komandalar və kodlar da silinir
create or replace function admin_reset(p_token uuid, p_wipe_teams boolean default false) returns jsonb language plpgsql security definer set search_path=public as $$
begin
  perform _admin(p_token);
  delete from answers; delete from suggestions; delete from chat_messages; delete from stage_participants; delete from audit_events;
  if p_wipe_teams then delete from teams; end if;
  delete from sessions where kind <> 'admin';
  update game set stage_seq=1, current_index=-1, started_at=null, revealed=false, finished=false, test_mode=false, display_mode='normal', chat_on=null where id=1;
  insert into stage_participants(stage_seq,subject_id) select 1, id from teams;
  return jsonb_build_object('ok',true);
end $$;

-- =====================================================================
-- İcazələr: yalnız aşağıdakı API funksiyaları anon üçün açıqdır
-- =====================================================================
revoke execute on all functions in schema public from public, anon, authenticated;
grant execute on function
  login(text), get_state(uuid), submit_answer(uuid,int), suggest(uuid,int), send_chat(uuid,text),
  admin_login(text), admin_state(uuid), admin_add_team(uuid,text,text,text), admin_update_team(uuid,bigint,text,text,text),
  admin_delete_team(uuid,bigint), admin_regen_codes(uuid,bigint), admin_set_stage(uuid,int,bigint[]), admin_advance(uuid),
  admin_start(uuid,boolean), admin_set_test(uuid,boolean), admin_reveal(uuid), admin_next(uuid), admin_display_mode(uuid,text),
  admin_set_chat(uuid,boolean), admin_chat_log(uuid,bigint), admin_export(uuid), admin_reset(uuid,boolean)
to anon, authenticated;
