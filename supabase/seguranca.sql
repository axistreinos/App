-- ÁXIS · reforço de segurança (revisão de 07/12/2026)
-- Rode depois de midia.sql. Pode rodar de novo sem problema.
--
-- 1. Permissões mínimas: visitante (anon) não toca em tabela nenhuma; ninguém da API pode TRUNCATE.
-- 2. Limites de tamanho em tudo que o usuário escreve (o banco recusa, mesmo vindo direto pela API).
-- 3. Código de convite: no máximo 10 erros por hora por conta.
-- 4. Papel de personal/admin só vale com o e-mail confirmado.
-- 5. Registro de acessos (login) com alerta de acesso suspeito para o administrador.

-- ---------------------------------------------------------------------------
-- 1. Permissões
-- ---------------------------------------------------------------------------
revoke all on all tables in schema public from anon;
revoke truncate, references, trigger on all tables in schema public from authenticated;
alter default privileges in schema public revoke all on tables from anon;
alter default privileges in schema public revoke truncate, references, trigger on tables from authenticated;

-- pg_net (requisições HTTP feitas pelo banco): tenta tirar o acesso de quem usa a API. No Supabase hospedado
-- essas permissões são do dono da extensão (supabase_admin) e não mudam; o schema net também não fica exposto na API.
do $$ begin
  if exists (select 1 from pg_namespace where nspname = 'net') then
    execute 'revoke execute on all functions in schema net from anon, authenticated';
    execute 'revoke usage on schema net from anon, authenticated';
  end if;
end $$;

-- ---------------------------------------------------------------------------
-- 2. Limites de tamanho
-- ---------------------------------------------------------------------------
alter table public.profiles drop constraint if exists profiles_nome_tam;
alter table public.profiles add constraint profiles_nome_tam check (length(nome) <= 120);
alter table public.alunos drop constraint if exists alunos_textos_tam;
alter table public.alunos add constraint alunos_textos_tam
  check (length(coalesce(objetivo, '')) <= 200 and length(coalesce(observacoes, '')) <= 2000 and length(coalesce(convite, '')) <= 16);
alter table public.fichas drop constraint if exists fichas_plano_tam;
alter table public.fichas add constraint fichas_plano_tam check (pg_column_size(plano) <= 262144);
alter table public.sessoes drop constraint if exists sessoes_tam;
alter table public.sessoes add constraint sessoes_tam check (pg_column_size(dados) <= 65536 and length(treino) <= 8);
alter table public.avaliacoes drop constraint if exists avaliacoes_tam;
alter table public.avaliacoes add constraint avaliacoes_tam
  check (pg_column_size(dados) <= 65536 and coalesce(array_length(fotos, 1), 0) <= 12);
alter table public.personais drop constraint if exists personais_tam;
alter table public.personais add constraint personais_tam
  check (length(coalesce(nome, '')) <= 120 and length(email) <= 200 and email ~ '^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$');

-- ---------------------------------------------------------------------------
-- 3. Convite: limite de tentativas erradas
-- ---------------------------------------------------------------------------
create table if not exists public.convite_tentativas (
  user_id uuid not null,
  em timestamptz not null default now()
);
create index if not exists convite_tentativas_idx on public.convite_tentativas (user_id, em desc);
alter table public.convite_tentativas enable row level security;
revoke all on public.convite_tentativas from anon, authenticated;

-- Código errado não levanta erro (o erro desfaria o registro da tentativa): devolve vazio e o app avisa.
create or replace function public.usar_convite(codigo text) returns alunos
language plpgsql security definer set search_path = public as $$
declare r alunos;
begin
  if auth.uid() is null then raise exception 'Entre na sua conta primeiro'; end if;
  if (select count(*) from convite_tentativas where user_id = auth.uid() and em > now() - interval '1 hour') >= 10 then
    raise exception 'Muitas tentativas de código de convite. Espere uma hora e tente de novo.';
  end if;
  select * into r from alunos where convite = upper(trim(coalesce(codigo, ''))) for update;
  if not found then
    insert into convite_tentativas (user_id) values (auth.uid());
    return null;
  end if;
  if r.user_id = auth.uid() then return r; end if;
  if r.user_id is not null then raise exception 'Este convite já foi usado por outra conta'; end if;
  if exists (select 1 from alunos where user_id = auth.uid()) then raise exception 'Sua conta já está ligada a outro cadastro de aluno'; end if;
  perform set_config('axis.convite', 'on', true);
  update alunos set user_id = auth.uid() where id = r.id returning * into r;
  perform set_config('axis.convite', '', true);
  return r;
end $$;
revoke all on function public.usar_convite(text) from public, anon;
grant execute on function public.usar_convite(text) to authenticated;

-- ---------------------------------------------------------------------------
-- 4. Papel só com e-mail confirmado
-- ---------------------------------------------------------------------------
create or replace function public.papel_para(p_email text) returns text
language sql stable security definer set search_path = public as $$
  select case
    when exists (select 1 from admins a where a.email = lower(p_email)) then 'admin'
    when exists (select 1 from personais p where p.email = lower(p_email) and p.ativo) then 'personal'
    else 'aluno' end;
$$;
revoke all on function public.papel_para(text) from public, anon, authenticated;

create or replace function public.novo_usuario() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  insert into profiles (id, email, nome, papel) values (
    new.id, new.email,
    left(coalesce(nullif(trim(new.raw_user_meta_data ->> 'nome'), ''), split_part(new.email, '@', 1)), 120),
    case when new.email_confirmed_at is not null then papel_para(new.email) else 'aluno' end)
  on conflict (id) do nothing;
  return new;
end $$;
revoke all on function public.novo_usuario() from public, anon, authenticated;

create or replace function public.ao_confirmar_email() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if old.email_confirmed_at is null and new.email_confirmed_at is not null then
    update profiles set papel = papel_para(new.email) where id = new.id and papel = 'aluno' and papel_para(new.email) <> 'aluno';
  end if;
  return new;
end $$;
revoke all on function public.ao_confirmar_email() from public, anon, authenticated;
drop trigger if exists ao_confirmar_email on auth.users;
create trigger ao_confirmar_email after update of email_confirmed_at on auth.users
  for each row execute function public.ao_confirmar_email();

create or replace function public.admin_add_personal(p_email text, p_nome text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare e text := lower(trim(coalesce(p_email, ''))); n text := nullif(trim(coalesce(p_nome, '')), '');
begin
  if not eh_admin() then raise exception 'Acesso só para o administrador'; end if;
  if e !~ '^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$' or length(e) > 200 then raise exception 'E-mail inválido'; end if;
  if exists (select 1 from admins where email = e) then raise exception 'Este e-mail é da conta de administrador'; end if;
  if length(n) > 120 then raise exception 'Nome muito longo'; end if;
  insert into personais (email, nome, ativo, criado_por) values (e, n, true, auth.uid())
  on conflict (email) do update set nome = coalesce(excluded.nome, personais.nome), ativo = true;
  -- conta que já existe só vira personal se o e-mail dela estiver confirmado
  update profiles p set papel = 'personal'
   where lower(p.email) = e and p.papel = 'aluno'
     and exists (select 1 from auth.users u where u.id = p.id and u.email_confirmed_at is not null);
  return jsonb_build_object('email', e, 'conta', exists (select 1 from profiles where lower(email) = e));
end $$;
revoke all on function public.admin_add_personal(text, text) from public, anon;
grant execute on function public.admin_add_personal(text, text) to authenticated;

-- ---------------------------------------------------------------------------
-- 5. Acessos e alerta de login suspeito
-- ---------------------------------------------------------------------------
create table if not exists public.acessos (
  id bigint generated always as identity primary key,
  user_id uuid not null,
  email text,
  papel text,
  ip inet,
  user_agent text,
  em timestamptz not null default now(),
  suspeito text
);
create index if not exists acessos_user_idx on public.acessos (user_id, em desc);
create index if not exists acessos_ip_idx on public.acessos (ip, em desc);
create index if not exists acessos_suspeito_idx on public.acessos (em desc) where suspeito is not null;
alter table public.acessos enable row level security;
revoke all on public.acessos from anon, authenticated;
grant select on public.acessos to authenticated;
drop policy if exists "ver os proprios acessos" on public.acessos;
create policy "ver os proprios acessos" on public.acessos for select to authenticated
  using (user_id = (select auth.uid()));

-- Cada login cria uma sessão em auth.sessions. Este gatilho registra o acesso e decide se é suspeito:
--   · conta de personal ou admin entrando de aparelho E rede nunca vistos nos últimos 90 dias
--   · 5 ou mais logins da mesma conta em 15 minutos
--   · o mesmo IP entrando em 3 ou mais contas diferentes em 15 minutos
-- Suspeito vira notificação para os administradores (e para o dono da conta) pela fila de avisos.
-- Qualquer erro aqui é engolido: o registro nunca pode impedir um login.
create or replace function public.registrar_acesso() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
  v_email text; v_papel text; motivo text; n int; contas int; ua text := left(new.user_agent, 300);
begin
  begin
    select p.email, p.papel into v_email, v_papel from public.profiles p where p.id = new.user_id;
    if v_papel in ('admin', 'personal')
       and exists (select 1 from public.acessos a where a.user_id = new.user_id)
       and not exists (select 1 from public.acessos a where a.user_id = new.user_id and a.em > now() - interval '90 days'
                        and (a.ip = new.ip or a.user_agent = ua)) then
      motivo := 'aparelho e rede novos';
    end if;
    select count(*) into n from public.acessos a where a.user_id = new.user_id and a.em > now() - interval '15 minutes';
    if n >= 4 then motivo := concat_ws('; ', motivo, 'muitos logins seguidos'); end if;
    if new.ip is not null then
      select count(distinct a.user_id) into contas from public.acessos a
       where a.ip = new.ip and a.em > now() - interval '15 minutes' and a.user_id <> new.user_id;
      if contas >= 2 then motivo := concat_ws('; ', motivo, 'mesmo IP entrando em várias contas'); end if;
    end if;

    insert into public.acessos (user_id, email, papel, ip, user_agent, suspeito)
    values (new.user_id, v_email, v_papel, new.ip, ua, motivo);

    if motivo is not null then
      declare d uuid;
      begin
        for d in select p.id from public.profiles p where p.papel = 'admin'
                 union select new.user_id where v_papel in ('admin', 'personal') loop
          begin
            insert into public.avisos (id, user_id, espera_s, titulo, corpo, tag)
            values (gen_random_uuid(), d, 0, 'Alerta de segurança',
                    left(case when d = new.user_id then 'Novo acesso na sua conta: ' else coalesce(split_part(v_email, '@', 1), 'conta') || ': ' end || motivo, 200),
                    'seguranca');
          exception when others then null;
          end;
        end loop;
      end;
    end if;
  exception when others then
    null;
  end;
  return new;
end $$;
revoke all on function public.registrar_acesso() from public, anon, authenticated;
drop trigger if exists ao_criar_sessao on auth.sessions;
create trigger ao_criar_sessao after insert on auth.sessions
  for each row execute function public.registrar_acesso();

-- Painel do admin: acessos recentes (todos e suspeitos)
create or replace function public.admin_acessos(p_dias int default 30) returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  if not eh_admin() then raise exception 'Acesso só para o administrador'; end if;
  return jsonb_build_object(
    'suspeitos', coalesce((select jsonb_agg(x order by x.em desc) from (
        select a.em, a.email, a.papel, host(a.ip) as ip, a.user_agent as ua, a.suspeito from acessos a
         where a.suspeito is not null and a.em > now() - make_interval(days => greatest(1, least(p_dias, 90)))
         order by a.em desc limit 50) x), '[]'::jsonb),
    'recentes', coalesce((select jsonb_agg(x order by x.em desc) from (
        select a.em, a.email, a.papel, host(a.ip) as ip, a.user_agent as ua, a.suspeito from acessos a
         order by a.em desc limit 20) x), '[]'::jsonb));
end $$;
revoke all on function public.admin_acessos(int) from public, anon;
grant execute on function public.admin_acessos(int) to authenticated;

-- Limpeza: acessos guardados por 90 dias e tentativas de convite por 1 dia (junto com a limpeza que já existia)
create or replace function public.axis_limpeza() returns void
language plpgsql security definer set search_path = '' as $$
begin
  begin
    delete from public.push_inscricoes where endpoint in (
      select jsonb_array_elements_text(r.content::jsonb -> 'gone') from net._http_response r
       where r.status_code = 200 and r.content like '{"axis":%' and r.created > now() - interval '3 hours');
  exception when others then null;
  end;
  delete from public.avisos where criado_em < now() - interval '1 day';
  delete from public.push_inscricoes where atualizado_em < now() - interval '180 days';
  delete from public.acessos where em < now() - interval '90 days';
  delete from public.convite_tentativas where em < now() - interval '1 day';
  begin
    delete from cron.job_run_details where end_time < now() - interval '1 hour';
  exception when others then null;
  end;
end $$;
revoke all on function public.axis_limpeza() from public, anon, authenticated;
