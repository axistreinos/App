-- ÁXIS · fotos e vídeos dos exercícios
-- Rode depois de schema.sql. Pode rodar de novo sem problema.
--
-- Bucket privado "exercicios". Pasta = id do personal, para a mesma mídia servir a vários alunos
-- (quando ele copia a ficha de um aluno para outro). Arquivo: <id do personal>/<uuid>.jpg|mp4|mov|webm
--   · o personal envia e apaga só na própria pasta
--   · vê: o próprio personal e os alunos ligados a ele
-- O app usa endereços assinados (7 dias), nunca públicos.

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('exercicios', 'exercicios', false, 52428800,
        array['image/jpeg', 'image/png', 'image/webp', 'video/mp4', 'video/quicktime', 'video/webm'])
on conflict (id) do update
  set public = false,
      file_size_limit = excluded.file_size_limit,
      allowed_mime_types = excluded.allowed_mime_types;

-- Quem pode ver a pasta de um personal: ele mesmo e os alunos ligados a ele
create or replace function public.ve_midia_de(p uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select p is not null and (p = auth.uid() or exists (select 1 from alunos where personal_id = p and user_id = auth.uid()));
$$;
revoke all on function public.ve_midia_de(uuid) from public, anon;
grant execute on function public.ve_midia_de(uuid) to authenticated;

drop policy if exists "axis ver midia" on storage.objects;
create policy "axis ver midia" on storage.objects for select to authenticated
  using (bucket_id = 'exercicios' and public.ve_midia_de(public.uuid_ou_nulo((storage.foldername(name))[1])));

drop policy if exists "axis enviar midia" on storage.objects;
create policy "axis enviar midia" on storage.objects for insert to authenticated
  with check (bucket_id = 'exercicios'
              and (storage.foldername(name))[1] = (select auth.uid())::text
              and public.eh_personal());

drop policy if exists "axis apagar midia" on storage.objects;
create policy "axis apagar midia" on storage.objects for delete to authenticated
  using (bucket_id = 'exercicios' and (storage.foldername(name))[1] = (select auth.uid())::text);
