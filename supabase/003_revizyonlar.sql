-- =====================================================================
-- GÜNCELLEME 003 — schema.sql'i daha önce çalıştırdıysan bunu da çalıştır.
-- 1) Yalnızca .edu.tr uzantılı e-postalar
-- 2) Yazar, Birincil Editör onayına kadar ve revizyon aşamalarında makaleyi düzenleyebilir
-- 3) Birincil Editör makaleyi kalıcı olarak silebilir
-- 4) Site içi bildirimler e-posta olarak da gönderilir (pg_net → /api/notify)
-- Birden fazla kez çalıştırılabilir.
-- =====================================================================

create extension if not exists pg_net;

-- Sitenin adresi (bildirim e-postası servisi burada çalışır)
create or replace function private.app_url() returns text
language sql immutable as $$ select 'https://noron-makale-takip.vercel.app'::text $$;

-- ---------------------------------------------------------------------
-- 1) Yalnızca edu.tr
-- ---------------------------------------------------------------------
create or replace function private.enforce_edu_email() returns trigger
language plpgsql as $$
begin
  if new.email is not null and lower(new.email) !~ '\.edu\.tr$' then
    raise exception 'Yalnızca edu.tr uzantılı e-posta adresleri kullanılabilir.';
  end if;
  if coalesce(new.email_change, '') <> '' and lower(new.email_change) !~ '\.edu\.tr$' then
    raise exception 'Yalnızca edu.tr uzantılı e-posta adresleri kullanılabilir.';
  end if;
  return new;
end $$;

drop trigger if exists enforce_edu_email on auth.users;
create trigger enforce_edu_email
  before insert or update of email, email_change on auth.users
  for each row execute function private.enforce_edu_email();

grant execute on function private.enforce_edu_email() to supabase_auth_admin;

-- ---------------------------------------------------------------------
-- 2) Yazar düzenlemesi
-- ---------------------------------------------------------------------
create or replace function private.author_editable(s public.article_status) returns boolean
language sql immutable as $$
  select s in ('draft', 'editor1_review', 'editor_revision', 'reviewer_revision', 'rework', 'journal_revision')
$$;

create or replace function public.update_article(p_article uuid, p_title text, p_abstract text, p_authors jsonb, p_pdf_changed boolean default false)
returns void language plpgsql security definer set search_path = public as $$
declare a public.articles; au jsonb;
begin
  a := private.get_article(p_article);
  if not public.is_article_author(p_article) then raise exception 'Makaleyi yalnızca yazarları düzenleyebilir.'; end if;
  if not private.author_editable(a.status) then
    raise exception 'Makale bu aşamada düzenlenemez. Değişiklik için revizyon beklenmelidir.';
  end if;
  if coalesce(trim(p_title), '') = '' or coalesce(trim(p_abstract), '') = '' then
    raise exception 'Başlık ve abstract zorunludur.';
  end if;
  if jsonb_array_length(coalesce(p_authors, '[]')) = 0 then raise exception 'En az bir yazar girilmelidir.'; end if;

  update public.articles set title = trim(p_title), abstract = trim(p_abstract), updated_at = now() where id = p_article;
  delete from public.article_authors where article_id = p_article;
  for au in select * from jsonb_array_elements(p_authors) loop
    insert into public.article_authors (article_id, position, user_id, name)
    values (p_article, (au->>'position')::int, nullif(au->>'user_id', '')::uuid, au->>'name');
  end loop;
  if not exists (select 1 from public.article_authors where article_id = p_article and position = 1) then
    raise exception '1. yazar zorunludur.';
  end if;

  perform private.log(p_article, case when p_pdf_changed then 'Yazar makaleyi düzenledi (PDF güncellendi)' else 'Yazar makale bilgilerini düzenledi' end);
  if a.status = 'editor1_review' then
    perform private.notify(private.role_ids(array['primary_editor']::public.app_role[]), p_article,
      private.title_of(p_article) || ' yazar tarafından düzenlendi.');
  end if;
end $$;

-- Makale PDF'i yalnızca düzenlenebilir aşamalarda yüklenebilir
create or replace function public.add_file(p_article uuid, p_kind text, p_path text, p_name text)
returns uuid language plpgsql security definer set search_path = public as $$
declare fid uuid; st public.article_status;
begin
  if split_part(p_path, '/', 1) <> p_article::text then raise exception 'Geçersiz dosya yolu.'; end if;
  select status into st from public.articles where id = p_article;
  if not found then raise exception 'Makale bulunamadı.'; end if;

  if p_kind in ('manuscript', 'response') and not public.is_article_author(p_article) then
    raise exception 'Bu dosyayı yalnızca yazarlar yükleyebilir.';
  elsif p_kind = 'manuscript' and not private.author_editable(st) then
    raise exception 'Makale PDF''i bu aşamada değiştirilemez.';
  elsif p_kind in ('editor_note', 'journal_file')
        and not (public.has_role('primary_editor') or public.has_role('secondary_editor')) then
    raise exception 'Bu dosyayı yalnızca editörler yükleyebilir.';
  elsif p_kind = 'reviewer_file' and not public.is_article_reviewer(p_article) then
    raise exception 'Bu dosyayı yalnızca atanmış hakemler yükleyebilir.';
  end if;

  insert into public.article_files (article_id, kind, path, file_name, uploaded_by)
  values (p_article, p_kind, p_path, p_name, auth.uid()) returning id into fid;
  return fid;
end $$;

-- ---------------------------------------------------------------------
-- 3) Silme (yalnızca Birincil Editör, kalıcı)
--    Dosyalar uygulama tarafından Storage API ile önce silinir.
-- ---------------------------------------------------------------------
create or replace function public.delete_article(p_article uuid)
returns void language plpgsql security definer set search_path = public as $$
declare a public.articles; authors uuid[];
begin
  a := private.get_article(p_article);
  if not public.has_role('primary_editor') then raise exception 'Makaleyi yalnızca Birincil Editör silebilir.'; end if;
  authors := private.author_ids(p_article);
  delete from public.articles where id = p_article;
  perform private.notify(authors, null, '"' || a.title || '" başlıklı makale Birincil Editör tarafından silindi.');
end $$;

drop policy if exists "article files delete" on storage.objects;
create policy "article files delete" on storage.objects for delete to authenticated
  using (bucket_id = 'articles' and public.has_role('primary_editor'));

-- ---------------------------------------------------------------------
-- 4) Bildirim e-postaları
--    Her yeni bildirimde /api/notify adresine yalnızca {id, token} gönderilir.
--    Servis, içeriği claim_notification_email ile (token eşleşirse, bir kez) alır.
-- ---------------------------------------------------------------------
alter table public.notifications add column if not exists email_token uuid not null default gen_random_uuid();
alter table public.notifications add column if not exists emailed_at timestamptz;

create or replace function private.queue_notification_email() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  begin
    perform net.http_post(
      url := private.app_url() || '/api/notify',
      body := jsonb_build_object('id', new.id, 'token', new.email_token),
      headers := '{"Content-Type": "application/json"}'::jsonb
    );
  exception when others then
    -- e-posta kuyruğu hata verirse site içi bildirim yine de kaydedilir
    null;
  end;
  return new;
end $$;

drop trigger if exists notification_email on public.notifications;
create trigger notification_email
  after insert on public.notifications
  for each row execute function private.queue_notification_email();

create or replace function public.claim_notification_email(p_id bigint, p_token uuid)
returns table (email text, full_name text, message text, article_id uuid, article_title text)
language plpgsql security definer set search_path = public as $$
#variable_conflict use_column
begin
  return query
  with n as (
    update public.notifications
       set emailed_at = now()
     where id = p_id and email_token = p_token and emailed_at is null
    returning notifications.user_id, notifications.message, notifications.article_id
  )
  select p.email, p.full_name, n.message, n.article_id, a.title
    from n join public.profiles p on p.id = n.user_id
    left join public.articles a on a.id = n.article_id;
end $$;

revoke execute on function public.claim_notification_email(bigint, uuid) from public;
grant execute on function public.claim_notification_email(bigint, uuid) to anon, authenticated;

revoke execute on function public.update_article(uuid, text, text, jsonb, boolean), public.delete_article(uuid) from public, anon;
grant execute on function public.update_article(uuid, text, text, jsonb, boolean), public.delete_article(uuid) to authenticated;
revoke all on schema private from public, anon, authenticated;
revoke execute on all functions in schema private from public, anon, authenticated;
grant usage on schema private to supabase_auth_admin;
grant execute on function private.handle_new_user(), private.handle_user_email_change(), private.enforce_edu_email() to supabase_auth_admin;
