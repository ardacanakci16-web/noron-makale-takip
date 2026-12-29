-- =====================================================================
-- 009: Yazar dosya yönetimi (yüklenen dosyaları geri çekme ve değiştirme)
--   - Yalnızca makalenin yazarı, yalnızca yazar dosyalarını ('manuscript', 'response')
--     ve yalnızca düzenlemeye açık aşamalarda geri çekebilir / değiştirebilir.
--   - Tüm işlemler süreç geçmişine (article_events) ve ISO 9001 denetim izine
--     (audit_logs) kaydedilir.
-- Supabase SQL Editor'de çalıştırın (birden fazla kez çalıştırmak güvenlidir).
-- =====================================================================

-- 1) Yazar: yüklediği dosyayı geri çek
create or replace function public.delete_author_file(p_file_id uuid)
returns text language plpgsql security definer set search_path = public as $$
declare
  f public.article_files;
  a public.articles;
  manuscript_count int;
begin
  select * into f from public.article_files where id = p_file_id for update;
  if not found then raise exception 'Dosya bulunamadı.'; end if;

  a := private.get_article(f.article_id);
  if not public.is_article_author(f.article_id) then
    raise exception 'Yalnızca makalenin yazarları dosya geri çekebilir.';
  end if;
  if f.kind not in ('manuscript', 'response') then
    raise exception 'Yalnızca yazar tarafından yüklenen dosyalar geri çekilebilir.';
  end if;
  if not private.author_editable(a.status) then
    raise exception 'Makale bu aşamadayken dosya geri çekilemez.';
  end if;

  if f.kind = 'manuscript' and a.status = 'editor1_review' then
    select count(*) into manuscript_count
      from public.article_files
     where article_id = f.article_id and kind = 'manuscript';
    if manuscript_count <= 1 then
      raise exception 'Birincil Editör onayındayken tek makale PDF''i geri çekilemez; "Değiştir" ile yenisini yükleyebilirsiniz.';
    end if;
  end if;

  delete from public.article_files where id = p_file_id;

  perform private.log(f.article_id, 'Yazar dosyayı geri çekti: ' || f.file_name);
  perform private.audit(
    'article_file',
    f.id::text,
    'DELETE',
    '[' || coalesce(a.doc_code, a.id::text) || '] Yazar dosyayı geri çekti: ' || f.file_name,
    jsonb_build_object('article_id', f.article_id, 'kind', f.kind, 'file_name', f.file_name, 'version', f.version)
  );

  if a.status = 'editor1_review' then
    perform private.notify(
      private.role_ids(array['primary_editor']::public.app_role[]),
      f.article_id,
      private.title_of(f.article_id) || ' için yazar bir dosyayı geri çekti: ' || f.file_name
    );
  end if;

  return f.path;
end $$;

-- 2) Yazar: yüklediği dosyayı yenisiyle atomik olarak değiştir
create or replace function public.replace_author_file(
  p_old_file_id uuid,
  p_new_path text,
  p_new_name text
) returns text language plpgsql security definer set search_path = public as $$
declare
  old_f public.article_files;
  a public.articles;
  next_ver int;
begin
  select * into old_f from public.article_files where id = p_old_file_id for update;
  if not found then raise exception 'Değiştirilecek dosya bulunamadı.'; end if;

  a := private.get_article(old_f.article_id);
  if not public.is_article_author(old_f.article_id) then
    raise exception 'Yalnızca makalenin yazarları dosya değiştirebilir.';
  end if;
  if old_f.kind not in ('manuscript', 'response') then
    raise exception 'Yalnızca yazar tarafından yüklenen dosyalar değiştirilebilir.';
  end if;
  if not private.author_editable(a.status) then
    raise exception 'Makale bu aşamadayken dosya değiştirilemez.';
  end if;

  if p_new_path is null or p_new_path !~ '^[0-9a-f-]{36}/[a-z0-9_.-]+$' or p_new_path like '%..%' then
    raise exception 'Geçersiz dosya yolu.';
  end if;
  if split_part(p_new_path, '/', 1) <> old_f.article_id::text then
    raise exception 'Geçersiz dosya yolu.';
  end if;
  if coalesce(trim(p_new_name), '') = '' or length(p_new_name) > 255 then
    raise exception 'Geçersiz dosya adı.';
  end if;
  if lower(p_new_name) ~ '\.(html?|svg|js|mjs|cjs|php|exe|bat|cmd|ps1|sh)$'
     or lower(p_new_path) ~ '\.(html?|svg|js|mjs|cjs|php|exe|bat|cmd|ps1|sh)$' then
    raise exception 'Bu dosya türü güvenlik nedeniyle yüklenemez.';
  end if;
  if old_f.kind = 'manuscript' and (lower(p_new_name) !~ '\.pdf$' or lower(p_new_path) !~ '\.pdf$') then
    raise exception 'Makale dosyası PDF (.pdf) olmalıdır.';
  end if;

  select coalesce(max(version), 0) + 1 into next_ver
    from public.article_files
   where article_id = old_f.article_id and kind = old_f.kind;

  insert into public.article_files (article_id, kind, path, file_name, uploaded_by, version)
  values (old_f.article_id, old_f.kind, p_new_path, trim(p_new_name), auth.uid(), next_ver);

  delete from public.article_files where id = p_old_file_id;

  perform private.log(old_f.article_id, 'Yazar dosyayı değiştirdi: ' || old_f.file_name || ' → ' || trim(p_new_name));
  perform private.audit(
    'article_file',
    old_f.id::text,
    'REPLACE',
    '[' || coalesce(a.doc_code, a.id::text) || '] Yazar dosyayı değiştirdi: ' || old_f.file_name || ' → ' || trim(p_new_name),
    jsonb_build_object(
      'article_id', old_f.article_id,
      'kind', old_f.kind,
      'old_file_name', old_f.file_name,
      'new_file_name', trim(p_new_name),
      'new_version', next_ver
    )
  );

  if a.status = 'editor1_review' then
    perform private.notify(
      private.role_ids(array['primary_editor']::public.app_role[]),
      old_f.article_id,
      private.title_of(old_f.article_id) || ' için yazar bir dosyayı güncelledi: ' || trim(p_new_name)
    );
  end if;

  return old_f.path;
end $$;

-- 3) Storage silme politikası: yazarlar yalnızca RPC ile kaydı silinmiş kendi yazar dosyalarını temizleyebilir
drop policy if exists "article files delete" on storage.objects;
create policy "article files delete" on storage.objects for delete to authenticated
  using (
    bucket_id = 'articles'
    and (
      public.has_role('primary_editor')
      or (
        public.is_article_author(((storage.foldername(name))[1])::uuid)
        and (name like '%/manuscript-%' or name like '%/response-%')
        and not exists (select 1 from public.article_files af where af.path = name)
      )
    )
  );

revoke execute on function
  public.delete_author_file(uuid),
  public.replace_author_file(uuid, text, text)
from public, anon;

grant execute on function
  public.delete_author_file(uuid),
  public.replace_author_file(uuid, text, text)
to authenticated;
