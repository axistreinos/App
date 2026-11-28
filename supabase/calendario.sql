-- ÁXIS · agenda de treino e calendário (assinatura .ics para iPhone, Google Agenda, Outlook)
-- Cada aluno pode ter dias e horário de treino (definidos por ele ou pelo personal).
-- Cada conta gera um link secreto de calendário: o aluno vê os próprios treinos;
-- o personal vê os treinos de todos os alunos. Pode rodar de novo.

create table if not exists public.agendas (
  aluno_id uuid primary key references public.alunos (id) on delete cascade,
  dias smallint[] not null default '{}' check (dias <@ array[0, 1, 2, 3, 4, 5, 6]::smallint[]),
  hora time not null default '18:00',
  duracao_min integer not null default 60 check (duracao_min between 10 and 300),
  atualizado_em timestamptz not null default now(),
  atualizado_por uuid references auth.users (id) on delete set null
);
create index if not exists agendas_atualizado_por_idx on public.agendas (atualizado_por);
alter table public.agendas enable row level security;

drop policy if exists "ver agenda" on public.agendas;
create policy "ver agenda" on public.agendas for select to authenticated using (public.pode_ver(aluno_id));
drop policy if exists "definir agenda" on public.agendas;
create policy "definir agenda" on public.agendas for insert to authenticated
  with check (public.eh_aluno(aluno_id) or public.eh_personal_de(aluno_id));
drop policy if exists "alterar agenda" on public.agendas;
create policy "alterar agenda" on public.agendas for update to authenticated
  using (public.eh_aluno(aluno_id) or public.eh_personal_de(aluno_id))
  with check (public.eh_aluno(aluno_id) or public.eh_personal_de(aluno_id));
drop policy if exists "apagar agenda" on public.agendas;
create policy "apagar agenda" on public.agendas for delete to authenticated
  using (public.eh_aluno(aluno_id) or public.eh_personal_de(aluno_id));

create or replace function public.marca_agenda() returns trigger
language plpgsql set search_path = '' as $$
begin
  new.atualizado_em := now();
  new.atualizado_por := coalesce(auth.uid(), new.atualizado_por);
  return new;
end $$;
drop trigger if exists marca_agenda on public.agendas;
create trigger marca_agenda before insert or update on public.agendas
  for each row execute function public.marca_agenda();
revoke all on function public.marca_agenda() from public, anon, authenticated;

-- Link secreto do calendário (um por conta; gerar de novo invalida o antigo)
create table if not exists public.calendarios (
  user_id uuid primary key references auth.users (id) on delete cascade,
  token text not null unique,
  criado_em timestamptz not null default now()
);
alter table public.calendarios enable row level security;
drop policy if exists "ver o proprio calendario" on public.calendarios;
create policy "ver o proprio calendario" on public.calendarios for select to authenticated
  using (user_id = (select auth.uid()));
revoke insert, update, delete on public.calendarios from anon, authenticated;

create or replace function public.link_calendario(p_novo boolean default false) returns text
language plpgsql security definer set search_path = public as $$
declare t text;
begin
  if auth.uid() is null then raise exception 'Entre na sua conta primeiro'; end if;
  if not coalesce(p_novo, false) then
    select token into t from calendarios where user_id = auth.uid();
    if t is not null then return t; end if;
  end if;
  t := replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', '');
  insert into calendarios (user_id, token) values (auth.uid(), t)
  on conflict (user_id) do update set token = excluded.token, criado_em = now();
  return t;
end $$;
revoke all on function public.link_calendario(boolean) from public, anon;
grant execute on function public.link_calendario(boolean) to authenticated;

-- Dados do calendário para quem tem o link (chamado pela função "calendario", sem login)
create or replace function public.calendario_feed(p_token text) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare
  u uuid;
  pr profiles;
  hoje date := (now() at time zone 'America/Sao_Paulo')::date;
begin
  if p_token is null or length(p_token) < 32 then return null; end if;
  select user_id into u from calendarios where token = p_token;
  if u is null then return null; end if;
  select * into pr from profiles where id = u;
  return jsonb_build_object(
    'nome', pr.nome, 'papel', pr.papel, 'hoje', hoje,
    'alunos', coalesce((
      select jsonb_agg(jsonb_build_object(
        'id', a.id, 'nome', a.nome, 'proprio', a.user_id = u,
        'agenda', (select jsonb_build_object('dias', g.dias, 'hora', to_char(g.hora, 'HH24:MI'), 'duracao', g.duracao_min)
                     from agendas g where g.aluno_id = a.id),
        'treinos', coalesce((select jsonb_agg(jsonb_build_object('id', x.t ->> 'id', 'nome', x.t ->> 'nome') order by x.ord)
                               from fichas f, jsonb_array_elements(f.plano -> 'treinos') with ordinality as x(t, ord)
                              where f.aluno_id = a.id), '[]'::jsonb),
        'sessoes', coalesce((select jsonb_agg(jsonb_build_object('id', s.id, 'data', s.data, 'treino', s.treino,
                                     'inicio', s.dados ->> 'criadoEm', 'dur', s.dados ->> 'duracaoMin') order by s.data)
                               from sessoes s where s.aluno_id = a.id and s.data > hoje - 180), '[]'::jsonb),
        'avaliacoes', coalesce((select jsonb_agg(distinct v.data) from avaliacoes v
                                 where v.aluno_id = a.id and v.data > hoje - 400), '[]'::jsonb)))
        from alunos a
       where a.ativo and (a.user_id = u or (a.personal_id = u and pr.papel = 'personal'))), '[]'::jsonb));
end $$;
revoke all on function public.calendario_feed(text) from public;
grant execute on function public.calendario_feed(text) to anon, authenticated;
