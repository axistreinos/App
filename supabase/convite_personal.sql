-- ÁXIS · convite de personal por link (WhatsApp), sem precisar do e-mail
-- Rode depois de seguranca.sql. Pode rodar de novo sem problema.
--
-- O admin informa só o nome e recebe um link …/#personal-CODIGO para mandar pelo WhatsApp.
-- A pessoa abre o link, cria a conta com o e-mail dela e confirma o e-mail. Na confirmação o convite é usado:
-- o e-mail entra na lista de personais e a conta vira personal. Quem já tem conta abre o link logado e o app aplica.
-- Convite: 10 letras/números (50 bits), uso único, vale 14 dias.

create table if not exists public.personal_convites (
  codigo text primary key check (codigo ~ '^[A-Z2-9]{10}$'),
  nome text not null check (length(trim(nome)) between 1 and 120),
  criado_por uuid,
  criado_em timestamptz not null default now(),
  expira_em timestamptz not null default now() + interval '14 days',
  usado_por uuid,
  usado_em timestamptz
);
alter table public.personal_convites enable row level security;
revoke all on public.personal_convites from anon, authenticated;

-- Código aleatório (bytes aleatórios do gerador do Postgres; 32 símbolos sem 0/O/1/I)
create or replace function public.gera_codigo_convite(n int default 10) returns text
language plpgsql volatile set search_path = '' as $$
declare
  a text := 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
  b bytea := uuid_send(gen_random_uuid()) || uuid_send(gen_random_uuid());
  idx int[] := array[0,1,2,3,4,10,11,12,13,14,16,17,18,19,20,26,27,28,29,30];
  s text := '';
begin
  for i in 1..least(n, 20) loop s := s || substr(a, (get_byte(b, idx[i]) % 32) + 1, 1); end loop;
  return s;
end $$;
revoke all on function public.gera_codigo_convite(int) from public, anon, authenticated;

-- Aplica o convite a uma conta (uso interno: gatilhos e usar_convite_personal)
create or replace function public.aplicar_convite_personal(p_uid uuid, p_email text, p_codigo text) returns text
language plpgsql security definer set search_path = public as $$
declare c personal_convites; e text := lower(trim(coalesce(p_email, '')));
begin
  if p_uid is null or e = '' or coalesce(p_codigo, '') = '' then return 'invalido'; end if;
  select * into c from personal_convites where codigo = upper(trim(p_codigo)) for update;
  if not found then return 'invalido'; end if;
  if c.usado_por is not null then return case when c.usado_por = p_uid then 'ok' else 'usado' end; end if;
  if c.expira_em < now() then return 'expirado'; end if;
  if exists (select 1 from admins where email = e) or exists (select 1 from profiles where id = p_uid and papel = 'admin') then return 'admin'; end if;
  insert into personais (email, nome, ativo, criado_por) values (e, c.nome, true, c.criado_por)
  on conflict (email) do update set ativo = true, nome = coalesce(personais.nome, excluded.nome);
  update profiles set papel = 'personal' where id = p_uid and papel = 'aluno';
  update personal_convites set usado_por = p_uid, usado_em = now() where codigo = c.codigo;
  return 'ok';
end $$;
revoke all on function public.aplicar_convite_personal(uuid, text, text) from public, anon, authenticated;

-- Admin: cria convite (só o nome)
create or replace function public.admin_convite_personal(p_nome text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare n text := nullif(trim(coalesce(p_nome, '')), ''); c text; e timestamptz := now() + interval '14 days';
begin
  if not eh_admin() then raise exception 'Acesso só para o administrador'; end if;
  if n is null then raise exception 'Informe o nome do personal'; end if;
  if length(n) > 120 then raise exception 'Nome muito longo'; end if;
  if (select count(*) from personal_convites where criado_em > now() - interval '1 day') >= 50 then
    raise exception 'Muitos convites hoje. Tente de novo amanhã.';
  end if;
  loop
    c := gera_codigo_convite(10);
    begin
      insert into personal_convites (codigo, nome, criado_por, expira_em) values (c, n, auth.uid(), e);
      exit;
    exception when unique_violation then null;
    end;
  end loop;
  return jsonb_build_object('codigo', c, 'nome', n, 'expira_em', e, 'vencido', false);
end $$;
revoke all on function public.admin_convite_personal(text) from public, anon;
grant execute on function public.admin_convite_personal(text) to authenticated;

-- Admin: cancela convite ainda não usado
create or replace function public.admin_cancelar_convite_personal(p_codigo text) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not eh_admin() then raise exception 'Acesso só para o administrador'; end if;
  delete from personal_convites where codigo = upper(trim(coalesce(p_codigo, ''))) and usado_por is null;
end $$;
revoke all on function public.admin_cancelar_convite_personal(text) from public, anon;
grant execute on function public.admin_cancelar_convite_personal(text) to authenticated;

-- Quem já tem conta (e e-mail confirmado) abre o link logado: o app chama esta função
create or replace function public.usar_convite_personal(p_codigo text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare v_email text; v_conf timestamptz; r text;
begin
  if auth.uid() is null then raise exception 'Entre na sua conta primeiro'; end if;
  if (select count(*) from convite_tentativas where user_id = auth.uid() and em > now() - interval '1 hour') >= 10 then
    raise exception 'Muitas tentativas de código de convite. Espere uma hora e tente de novo.';
  end if;
  select u.email, u.email_confirmed_at into v_email, v_conf from auth.users u where u.id = auth.uid();
  if v_conf is null then return jsonb_build_object('ok', false, 'motivo', 'confirmar'); end if;
  r := aplicar_convite_personal(auth.uid(), v_email, p_codigo);
  if r = 'invalido' then insert into convite_tentativas (user_id) values (auth.uid()); end if;
  return jsonb_build_object('ok', r = 'ok', 'motivo', r);
end $$;
revoke all on function public.usar_convite_personal(text) from public, anon;
grant execute on function public.usar_convite_personal(text) to authenticated;

-- Conta nova com convite no cadastro (guardado em raw_user_meta_data.convite_personal): aplica quando o e-mail é confirmado
create or replace function public.novo_usuario() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  insert into profiles (id, email, nome, papel) values (
    new.id, new.email,
    left(coalesce(nullif(trim(new.raw_user_meta_data ->> 'nome'), ''), split_part(new.email, '@', 1)), 120),
    case when new.email_confirmed_at is not null then papel_para(new.email) else 'aluno' end)
  on conflict (id) do nothing;
  if new.email_confirmed_at is not null and nullif(new.raw_user_meta_data ->> 'convite_personal', '') is not null then
    begin
      perform aplicar_convite_personal(new.id, new.email, new.raw_user_meta_data ->> 'convite_personal');
    exception when others then null;
    end;
  end if;
  return new;
end $$;
revoke all on function public.novo_usuario() from public, anon, authenticated;

create or replace function public.ao_confirmar_email() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if old.email_confirmed_at is null and new.email_confirmed_at is not null then
    update profiles set papel = papel_para(new.email) where id = new.id and papel = 'aluno' and papel_para(new.email) <> 'aluno';
    if nullif(new.raw_user_meta_data ->> 'convite_personal', '') is not null then
      begin
        perform aplicar_convite_personal(new.id, new.email, new.raw_user_meta_data ->> 'convite_personal');
      exception when others then null;
      end;
    end if;
  end if;
  return new;
end $$;
revoke all on function public.ao_confirmar_email() from public, anon, authenticated;

-- Painel do admin: personais (como antes) + convites por link ainda não usados
create or replace function public.admin_painel() returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare
  hoje date := (now() at time zone 'America/Sao_Paulo')::date;
begin
  if not eh_admin() then raise exception 'Acesso só para o administrador'; end if;
  return jsonb_build_object('gerado_em', now(), 'personais', coalesce((
    select jsonb_agg(x order by lower(x ->> 'nome')) from (
      select jsonb_build_object(
        'email', b.email,
        'nome', coalesce(nullif(trim(b.nome_conta), ''), nullif(trim(b.nome_conv), ''), split_part(b.email, '@', 1)),
        'status', case when b.id is null then 'pendente' when b.ativo and b.papel = 'personal' then 'ativo' else 'bloqueado' end,
        'desde', coalesce(b.conta_em, b.conv_em),
        'alunos', coalesce((
          select jsonb_agg(jsonb_build_object(
                   'id', a.id, 'nome', a.nome, 'objetivo', a.objetivo, 'ativo', a.ativo,
                   'ligado', a.user_id is not null, 'proprio', coalesce(a.user_id = a.personal_id, false),
                   'ultimo', (select max(s.data) from sessoes s where s.aluno_id = a.id),
                   'semana', (select count(*) from sessoes s where s.aluno_id = a.id and s.data > hoje - 7),
                   'mes', (select count(*) from sessoes s where s.aluno_id = a.id and s.data > hoje - 30),
                   'avaliacao', (select max(v.data) from avaliacoes v where v.aluno_id = a.id),
                   'criado_em', a.criado_em)
                 order by lower(a.nome))
            from alunos a where b.id is not null and a.personal_id = b.id), '[]'::jsonb)
      ) as x
      from (
        select p.email, p.nome as nome_conv, p.ativo, p.criado_em as conv_em,
               pr.id, pr.nome as nome_conta, pr.papel, pr.criado_em as conta_em
          from personais p
          left join profiles pr on lower(pr.email) = p.email and pr.papel <> 'admin'
        union all
        select lower(pr.email), null, true, null, pr.id, pr.nome, pr.papel, pr.criado_em
          from profiles pr
         where pr.papel = 'personal' and not exists (select 1 from personais p where p.email = lower(pr.email))
      ) b
    ) t), '[]'::jsonb),
    'convites', coalesce((
      select jsonb_agg(jsonb_build_object('codigo', c.codigo, 'nome', c.nome, 'criado_em', c.criado_em,
                                          'expira_em', c.expira_em, 'vencido', c.expira_em < now())
                       order by c.criado_em desc)
        from personal_convites c
       where c.usado_por is null and c.criado_em > now() - interval '60 days'), '[]'::jsonb));
end $$;
revoke all on function public.admin_painel() from public, anon;
grant execute on function public.admin_painel() to authenticated;

-- Limpeza: convites usados ou vencidos há mais de 60 dias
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
  delete from public.personal_convites where coalesce(usado_em, expira_em) < now() - interval '60 days';
  begin
    delete from cron.job_run_details where end_time < now() - interval '1 hour';
  exception when others then null;
  end;
end $$;
revoke all on function public.axis_limpeza() from public, anon, authenticated;
