-- =====================================================================
-- 008: Güvenlik Sertleştirmesi (OWASP / ISO 27001) + ISO 9001:2015 Uyumluluk
--   1) Stored XSS koruması: set_article_journal yalnızca http(s) URL kabul eder
--   2) Storage MIME whitelist + add_file path/uzantı/PDF sıkılaştırması
--   3) Kör hakemlik RLS sıkılaştırması + anonimleştirilmiş get_article_reviews RPC
--   4) Girdi sınırları (extend_review, assign_reviewers, title/abstract uzunluk)
--   5) ISO 9001 doküman takip kodu (NRN-YYYY-0001) ve dosya sürüm no (v1, v2...)
--   6) ISO 9001 değiştirilemez denetim izi (audit_logs) + gerekçeli silme kaydı
-- Supabase SQL Editor'de çalıştırın (birden fazla kez çalıştırmak güvenlidir).
-- =====================================================================

-- ---------------------------------------------------------------------
-- 1) ISO 9001 Doküman Takip Kodu (articles.doc_code: NRN-YYYY-0001)
-- ---------------------------------------------------------------------
create sequence if not exists public.article_doc_seq;

alter table public.articles add column if not exists doc_code text;

create or replace function private.assign_article_doc_code() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.doc_code is null or trim(new.doc_code) = '' then
    new.doc_code := 'NRN-' || to_char(coalesce(new.created_at, now()) at time zone 'Europe/Istanbul', 'YYYY')
                    || '-' || lpad(nextval('public.article_doc_seq')::text, 4, '0');
  end if;
  return new;
end $$;

drop trigger if exists trg_article_doc_code on public.articles;
create trigger trg_article_doc_code
  before insert on public.articles
  for each row execute function private.assign_article_doc_code();

-- Mevcut makalelere kronolojik sırayla doküman kodu ata
do $$
declare r record;
begin
  for r in select id, created_at from public.articles where doc_code is null order by created_at, id loop
    update public.articles
       set doc_code = 'NRN-' || to_char(r.created_at at time zone 'Europe/Istanbul', 'YYYY')
                      || '-' || lpad(nextval('public.article_doc_seq')::text, 4, '0')
     where id = r.id;
  end loop;
end $$;

create unique index if not exists articles_doc_code_uidx on public.articles (doc_code);

-- ---------------------------------------------------------------------
-- 2) ISO 9001 Dosya Sürüm Numaralandırma (article_files.version)
-- ---------------------------------------------------------------------
alter table public.article_files add column if not exists version int not null default 1;

with ranked as (
  select id, row_number() over (partition by article_id, kind order by created_at, id) as rn
    from public.article_files
)
update public.article_files f
   set version = ranked.rn
  from ranked
 where f.id = ranked.id
   and f.version is distinct from ranked.rn;

-- ---------------------------------------------------------------------
-- 3) ISO 9001 Değiştirilemez Denetim İzi (audit_logs — append-only)
-- ---------------------------------------------------------------------
create table if not exists public.audit_logs (
  id bigint generated always as identity primary key,
  actor_id uuid references public.profiles(id) on delete set null,
  actor_email text,
  entity_type text not null,
  entity_id text,
  action text not null,
  summary text not null,
  details jsonb,
  created_at timestamptz not null default now()
);

create index if not exists audit_logs_created_idx on public.audit_logs (created_at desc);
create index if not exists audit_logs_entity_idx on public.audit_logs (entity_type, created_at desc);

alter table public.audit_logs enable row level security;
drop policy if exists "audit logs read" on public.audit_logs;
create policy "audit logs read" on public.audit_logs for select to authenticated
  using (public.has_role('admin') or public.has_role('primary_editor'));

revoke all on public.audit_logs from anon;
revoke insert, update, delete, truncate on public.audit_logs from authenticated;
grant select on public.audit_logs to authenticated;

create or replace function private.audit(
  p_entity_type text,
  p_entity_id text,
  p_action text,
  p_summary text,
  p_details jsonb default null
) returns void language plpgsql security definer set search_path = public as $$
declare em text;
begin
  if auth.uid() is not null then
    select email into em from public.profiles where id = auth.uid();
  end if;
  insert into public.audit_logs (actor_id, actor_email, entity_type, entity_id, action, summary, details)
  values (auth.uid(), em, p_entity_type, p_entity_id, p_action, p_summary, p_details);
end $$;

-- Rol değişiklikleri denetim tetikleyicisi
create or replace function private.audit_user_roles() returns trigger
language plpgsql security definer set search_path = public as $$
declare target_email text;
begin
  if tg_op = 'INSERT' then
    select email into target_email from public.profiles where id = new.user_id;
    perform private.audit('user_role', new.user_id::text, 'GRANT',
      coalesce(target_email, new.user_id::text) || ' kullanıcısına "' || new.role::text || '" rolü verildi',
      jsonb_build_object('user_id', new.user_id, 'email', target_email, 'role', new.role));
    return new;
  elsif tg_op = 'DELETE' then
    select email into target_email from public.profiles where id = old.user_id;
    perform private.audit('user_role', old.user_id::text, 'REVOKE',
      coalesce(target_email, old.user_id::text) || ' kullanıcısından "' || old.role::text || '" rolü kaldırıldı',
      jsonb_build_object('user_id', old.user_id, 'email', target_email, 'role', old.role));
    return old;
  end if;
  return null;
end $$;

drop trigger if exists trg_audit_user_roles on public.user_roles;
create trigger trg_audit_user_roles
  after insert or delete on public.user_roles
  for each row execute function private.audit_user_roles();

-- Kayıt bekleyen rol davetleri denetim tetikleyicisi
create or replace function private.audit_role_invites() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if tg_op = 'INSERT' then
    perform private.audit('role_invite', new.email, 'INSERT',
      new.email || ' için "' || new.role::text || '" rol daveti eklendi',
      jsonb_build_object('email', new.email, 'role', new.role));
    return new;
  elsif tg_op = 'DELETE' then
    perform private.audit('role_invite', old.email, 'DELETE',
      old.email || ' için "' || old.role::text || '" rol daveti silindi',
      jsonb_build_object('email', old.email, 'role', old.role));
    return old;
  end if;
  return null;
end $$;

drop trigger if exists trg_audit_role_invites on public.role_invites;
create trigger trg_audit_role_invites
  after insert or delete on public.role_invites
  for each row execute function private.audit_role_invites();

-- Makale Listesi değişiklikleri denetim tetikleyicisi
create or replace function private.audit_publications() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if tg_op = 'INSERT' then
    perform private.audit('publication', new.id::text, 'INSERT',
      'Makale Listesi kaydı eklendi: ' || new.title,
      jsonb_build_object('title', new.title, 'journal', new.journal, 'status', new.status, 'author', new.author_name));
    return new;
  elsif tg_op = 'UPDATE' then
    perform private.audit('publication', new.id::text, 'UPDATE',
      'Makale Listesi kaydı güncellendi: ' || new.title || ' (' || old.status || ' → ' || new.status || ')',
      jsonb_build_object('title', new.title, 'old_status', old.status, 'new_status', new.status, 'journal', new.journal));
    return new;
  elsif tg_op = 'DELETE' then
    perform private.audit('publication', old.id::text, 'DELETE',
      'Makale Listesi kaydı silindi: ' || old.title,
      jsonb_build_object('title', old.title, 'journal', old.journal, 'status', old.status));
    return old;
  end if;
  return null;
end $$;

drop trigger if exists trg_audit_publications on public.publications;
create trigger trg_audit_publications
  after insert or update or delete on public.publications
  for each row execute function private.audit_publications();

-- Yazar Bilgileri değişiklikleri denetim tetikleyicisi
create or replace function private.audit_researchers() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if tg_op = 'INSERT' then
    perform private.audit('researcher', new.id::text, 'INSERT',
      'Yazar Bilgisi eklendi: ' || new.full_name,
      jsonb_build_object('full_name', new.full_name, 'orcid', new.orcid, 'email', new.email));
    return new;
  elsif tg_op = 'UPDATE' then
    perform private.audit('researcher', new.id::text, 'UPDATE',
      'Yazar Bilgisi güncellendi: ' || new.full_name,
      jsonb_build_object('full_name', new.full_name, 'orcid', new.orcid, 'email', new.email));
    return new;
  elsif tg_op = 'DELETE' then
    perform private.audit('researcher', old.id::text, 'DELETE',
      'Yazar Bilgisi silindi: ' || old.full_name,
      jsonb_build_object('full_name', old.full_name, 'orcid', old.orcid, 'email', old.email));
    return old;
  end if;
  return null;
end $$;

drop trigger if exists trg_audit_researchers on public.researchers;
create trigger trg_audit_researchers
  after insert or update or delete on public.researchers
  for each row execute function private.audit_researchers();

-- ---------------------------------------------------------------------
-- 4) Gerekçeli ve denetim izli makale silme (ISO 9001 Madde 7.5.3)
-- ---------------------------------------------------------------------
drop function if exists public.delete_article(uuid);
create or replace function public.delete_article(p_article uuid, p_reason text default null)
returns void language plpgsql security definer set search_path = public as $$
declare
  a public.articles;
  authors uuid[];
  author_names text[];
  ev_count int;
begin
  a := private.get_article(p_article);
  if not public.has_role('primary_editor') then
    raise exception 'Makaleyi yalnızca Birincil Editör silebilir.';
  end if;
  if coalesce(trim(p_reason), '') = '' then
    raise exception 'ISO 9001 kayıt izlenebilirliği için silme gerekçesi zorunludur.';
  end if;

  authors := private.author_ids(p_article);
  select array_agg(name order by position) into author_names from public.article_authors where article_id = p_article;
  select count(*) into ev_count from public.article_events where article_id = p_article;

  perform private.audit(
    'article',
    p_article::text,
    'ARTICLE_DELETE',
    '[' || coalesce(a.doc_code, p_article::text) || '] "' || a.title || '" makalesi silindi. Gerekçe: ' || trim(p_reason),
    jsonb_build_object(
      'doc_code', a.doc_code,
      'title', a.title,
      'status', a.status,
      'journal_name', a.journal_name,
      'authors', author_names,
      'events_count', ev_count,
      'reason', trim(p_reason)
    )
  );

  delete from public.articles where id = p_article;
  perform private.notify(authors, null, '"' || a.title || '" başlıklı makale Birincil Editör tarafından silindi. Gerekçe: ' || trim(p_reason));
end $$;

-- ---------------------------------------------------------------------
-- 5) Stored XSS Koruması (set_article_journal URL şema kontrolü)
-- ---------------------------------------------------------------------
create or replace function public.set_article_journal(
  p_article uuid, p_name text, p_publisher text, p_quartile text, p_indexes text, p_url text)
returns void language plpgsql security definer set search_path = public as $$
declare
  a public.articles;
  clean_url text;
begin
  a := private.get_article(p_article);
  if not (public.is_editor()
          or (public.is_article_author(p_article) and a.status not in ('accepted', 'archived'))) then
    raise exception 'Dergi bilgilerini yalnızca yazarlar ve editörler değiştirebilir.';
  end if;
  if coalesce(trim(p_name), '') = '' then raise exception 'Dergi adı giriniz.'; end if;

  clean_url := nullif(trim(coalesce(p_url, '')), '');
  if clean_url is not null and clean_url !~* '^https?://' then
    raise exception 'Dergi linki yalnızca http:// veya https:// ile başlayabilir.';
  end if;

  update public.articles
     set journal_name = trim(p_name),
         journal_publisher = nullif(trim(p_publisher), ''),
         journal_quartile = nullif(trim(p_quartile), ''),
         journal_indexes = nullif(trim(p_indexes), ''),
         journal_url = clean_url,
         updated_at = now()
   where id = p_article;
end $$;

-- ---------------------------------------------------------------------
-- 6) Storage MIME Whitelist + add_file Path/Uzantı/Sürüm Sıkılaştırması
-- ---------------------------------------------------------------------
update storage.buckets
   set allowed_mime_types = array[
     'application/pdf',
     'application/msword',
     'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
     'application/vnd.ms-excel',
     'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
     'application/vnd.ms-powerpoint',
     'application/vnd.openxmlformats-officedocument.presentationml.presentation',
     'application/zip',
     'application/x-zip-compressed',
     'application/x-rar-compressed',
     'application/gzip',
     'application/x-tex',
     'text/plain',
     'text/csv',
     'text/markdown',
     'image/png',
     'image/jpeg',
     'image/webp',
     'image/tiff',
     'application/octet-stream'
   ]
 where id = 'articles';

create or replace function public.add_file(p_article uuid, p_kind text, p_path text, p_name text)
returns uuid language plpgsql security definer set search_path = public as $$
declare
  fid uuid;
  st public.article_status;
  next_ver int;
begin
  if p_path is null or p_path !~ '^[0-9a-f-]{36}/[a-z0-9_.-]+$' or p_path like '%..%' then
    raise exception 'Geçersiz dosya yolu.';
  end if;
  if split_part(p_path, '/', 1) <> p_article::text then
    raise exception 'Geçersiz dosya yolu.';
  end if;
  if coalesce(trim(p_name), '') = '' or length(p_name) > 255 then
    raise exception 'Geçersiz dosya adı.';
  end if;
  if lower(p_name) ~ '\.(html?|svg|js|mjs|cjs|php|exe|bat|cmd|ps1|sh)$'
     or lower(p_path) ~ '\.(html?|svg|js|mjs|cjs|php|exe|bat|cmd|ps1|sh)$' then
    raise exception 'Bu dosya türü güvenlik nedeniyle yüklenemez.';
  end if;
  if p_kind = 'manuscript' and (lower(p_name) !~ '\.pdf$' or lower(p_path) !~ '\.pdf$') then
    raise exception 'Makale dosyası PDF (.pdf) olmalıdır.';
  end if;

  select status into st from public.articles where id = p_article;
  if not found then raise exception 'Makale bulunamadı.'; end if;

  if p_kind in ('manuscript', 'response') and not public.is_article_author(p_article) then
    raise exception 'Bu dosyayı yalnızca yazarlar yükleyebilir.';
  elsif p_kind = 'manuscript' and not private.author_editable(st) then
    raise exception 'Makale PDF''i bu aşamada değiştirilemez.';
  elsif p_kind = 'journal_template' and not public.has_role('primary_editor') then
    raise exception 'Dergi şablonunu yalnızca Birincil Editör yükleyebilir.';
  elsif p_kind in ('editor_note', 'journal_file')
        and not (public.has_role('primary_editor') or public.has_role('secondary_editor')) then
    raise exception 'Bu dosyayı yalnızca editörler yükleyebilir.';
  elsif p_kind = 'reviewer_file' and not public.is_article_reviewer(p_article) then
    raise exception 'Bu dosyayı yalnızca atanmış hakemler yükleyebilir.';
  end if;

  select coalesce(max(version), 0) + 1 into next_ver
    from public.article_files
   where article_id = p_article and kind = p_kind;

  insert into public.article_files (article_id, kind, path, file_name, uploaded_by, version)
  values (p_article, p_kind, p_path, trim(p_name), auth.uid(), next_ver)
  returning id into fid;
  return fid;
end $$;

-- ---------------------------------------------------------------------
-- 7) Kör Hakemlik (Blind Review) RLS & Anonim RPC Sıkılaştırması
-- ---------------------------------------------------------------------
-- Hakemler diğer hakemlerin dosyalarını REST API veya Storage üzerinden okuyamaz
drop policy if exists "files read" on public.article_files;
create policy "files read" on public.article_files for select to authenticated
  using (
    public.can_view_article(article_id)
    and not (
      kind = 'reviewer_file'
      and uploaded_by <> auth.uid()
      and not public.is_editor()
      and not public.is_article_author(article_id)
    )
  );

drop policy if exists "article files read" on storage.objects;
create policy "article files read" on storage.objects for select to authenticated
  using (
    bucket_id = 'articles'
    and public.can_view_article(((storage.foldername(name))[1])::uuid)
    and not (
      name like '%/reviewer_file-%'
      and not public.is_editor()
      and not public.is_article_author(((storage.foldername(name))[1])::uuid)
      and not exists (
        select 1 from public.article_files af
         where af.path = name and af.uploaded_by = auth.uid()
      )
    )
  );

-- reviewer_assignments: yazarlar doğrudan reviewer_id UUID'lerini okuyamasın
drop policy if exists "assignments read" on public.reviewer_assignments;
create policy "assignments read" on public.reviewer_assignments for select to authenticated
  using (reviewer_id = auth.uid() or public.is_editor());

-- Makale hakem değerlendirmelerini rolüne göre (yazara anonim, editöre isimli) döndüren RPC
create or replace function public.get_article_reviews(p_article uuid)
returns table (
  reviewer_id uuid,
  reviewer_label text,
  decision text,
  note text,
  decided_at timestamptz
) language plpgsql stable security definer set search_path = public as $$
begin
  if not public.can_view_article(p_article) then
    raise exception 'Bu makaleyi görüntüleme yetkiniz yok.';
  end if;

  if public.is_editor() then
    return query
    select ra.reviewer_id,
           coalesce(nullif(trim(p.full_name), ''), p.email) as reviewer_label,
           ra.decision,
           ra.note,
           ra.decided_at
      from public.reviewer_assignments ra
      join public.profiles p on p.id = ra.reviewer_id
     where ra.article_id = p_article
     order by ra.assigned_at, ra.reviewer_id;
  elsif public.is_article_author(p_article) then
    return query
    select null::uuid as reviewer_id,
           'Hakem ' || row_number() over (order by ra.assigned_at, ra.reviewer_id) as reviewer_label,
           ra.decision,
           ra.note,
           ra.decided_at
      from public.reviewer_assignments ra
     where ra.article_id = p_article
     order by ra.assigned_at, ra.reviewer_id;
  else
    -- Hakem yalnızca kendi atamasını görür
    return query
    select ra.reviewer_id,
           'Değerlendirmeniz'::text as reviewer_label,
           ra.decision,
           ra.note,
           ra.decided_at
      from public.reviewer_assignments ra
     where ra.article_id = p_article and ra.reviewer_id = auth.uid();
  end if;
end $$;

-- Hakem karar logu yazarlara actor_id sızdırmasın (actor_id = null)
create or replace function public.reviewer_decide(p_article uuid, p_decision text, p_note text default null)
returns void language plpgsql security definer set search_path = public as $$
declare a public.articles;
begin
  a := private.get_article(p_article);
  if not public.is_article_reviewer(p_article) then raise exception 'Bu makalenin hakemi değilsiniz.'; end if;
  if a.status <> 'under_review' then raise exception 'Makale değerlendirme aşamasında değil.'; end if;
  if p_decision not in ('approve', 'revision') then raise exception 'Geçersiz karar.'; end if;
  if p_decision = 'revision' and coalesce(trim(p_note), '') = '' then raise exception 'Revizyon notu zorunludur.'; end if;
  if a.review_deadline < now() then raise exception 'Değerlendirme süresi doldu.'; end if;

  update public.reviewer_assignments
     set decision = p_decision, note = nullif(trim(coalesce(p_note, '')), ''), decided_at = now()
   where article_id = p_article and reviewer_id = auth.uid() and decision is null;
  if not found then raise exception 'Bu tur için kararınızı zaten verdiniz.'; end if;

  insert into public.article_events (article_id, actor_id, action)
  values (p_article, null, case when p_decision = 'approve' then 'Bir hakem onayladı' else 'Bir hakem revizyon istedi' end);

  perform private.notify(private.role_ids(array['primary_editor','secondary_editor']::public.app_role[]),
    p_article, private.title_of(p_article) || ': bir hakem değerlendirmesini tamamladı.');
  perform private.evaluate_review(p_article);
end $$;

-- ---------------------------------------------------------------------
-- 8) Girdi Sınırları (extend_review, assign_reviewers, create/update_article)
-- ---------------------------------------------------------------------
create or replace function public.extend_review(p_article uuid, p_days int)
returns void language plpgsql security definer set search_path = public as $$
declare a public.articles;
begin
  a := private.get_article(p_article);
  if not (public.has_role('primary_editor') or public.has_role('secondary_editor')) then
    raise exception 'Yalnızca editörler süre uzatabilir.';
  end if;
  if a.status <> 'under_review' then raise exception 'Makale hakem değerlendirmesinde değil.'; end if;
  if p_days is null or p_days < 1 or p_days > 90 then
    raise exception 'Uzatma süresi 1 ile 90 gün arasında olmalıdır.';
  end if;
  update public.articles
     set review_deadline = greatest(review_deadline, now()) + make_interval(days => p_days),
         review_overdue_notified = false, updated_at = now()
   where id = p_article;
  perform private.log(p_article, 'Hakem süresi ' || p_days || ' gün uzatıldı');
  perform private.notify(array(select reviewer_id from public.reviewer_assignments
                               where article_id = p_article and decision is null),
    p_article, private.title_of(p_article) || ' için değerlendirme süreniz ' || p_days || ' gün uzatıldı.');
end $$;

create or replace function public.assign_reviewers(p_article uuid, p_reviewers uuid[], p_days int)
returns void language plpgsql security definer set search_path = public as $$
declare a public.articles; r uuid;
begin
  a := private.get_article(p_article);
  if not (public.has_role('primary_editor') or public.has_role('secondary_editor')) then
    raise exception 'Hakem atamasını editörler yapar.';
  end if;
  if a.status <> 'reviewer_assignment' then raise exception 'Makale hakem ataması aşamasında değil.'; end if;
  if (select count(distinct x) from unnest(p_reviewers) x) <> 3 then raise exception 'Tam olarak 3 farklı hakem seçilmelidir.'; end if;
  if p_days is null or p_days < 1 or p_days > 90 then raise exception 'Değerlendirme süresi 1 ile 90 gün arasında olmalıdır.'; end if;

  foreach r in array p_reviewers loop
    if not exists (select 1 from public.user_roles where user_id = r and role = 'reviewer') then
      raise exception 'Seçilen kişilerden biri Hakem rolüne sahip değil.';
    end if;
    if r = any(private.author_ids(p_article)) then
      raise exception 'Makalenin yazarı hakem olarak atanamaz.';
    end if;
  end loop;

  delete from public.reviewer_assignments where article_id = p_article;
  insert into public.reviewer_assignments (article_id, reviewer_id)
  select p_article, x from unnest(p_reviewers) x;

  update public.articles
     set status = 'under_review', review_days = p_days, review_overdue_notified = false,
         review_deadline = now() + make_interval(days => p_days), updated_at = now()
   where id = p_article;
  perform private.log(p_article, '3 hakem atandı (' || p_days || ' gün süre)');
  perform private.notify(p_reviewers, p_article,
    private.title_of(p_article) || ' size hakem olarak atandı. Süre: ' || p_days || ' gün.');
end $$;

create or replace function public.create_article(p_title text, p_abstract text, p_authors jsonb)
returns uuid language plpgsql security definer set search_path = public as $$
declare aid uuid; au jsonb;
begin
  if auth.uid() is null then raise exception 'Giriş yapmalısınız.'; end if;
  if coalesce(trim(p_title), '') = '' or coalesce(trim(p_abstract), '') = '' then
    raise exception 'Başlık ve abstract zorunludur.';
  end if;
  if length(trim(p_title)) > 500 or length(trim(p_abstract)) > 15000 then
    raise exception 'Başlık en fazla 500, abstract en fazla 15000 karakter olabilir.';
  end if;
  if jsonb_array_length(coalesce(p_authors, '[]')) = 0 then
    raise exception 'En az 1. yazar girilmelidir.';
  end if;

  insert into public.articles (title, abstract, owner_id)
  values (trim(p_title), trim(p_abstract), auth.uid()) returning id into aid;

  for au in select * from jsonb_array_elements(p_authors) loop
    insert into public.article_authors (article_id, position, user_id, name)
    values (aid, (au->>'position')::int, nullif(au->>'user_id', '')::uuid, au->>'name');
  end loop;

  if not exists (select 1 from public.article_authors where article_id = aid and position = 1) then
    raise exception '1. yazar zorunludur.';
  end if;

  perform private.log(aid, 'Makale oluşturuldu');
  return aid;
end $$;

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
  if length(trim(p_title)) > 500 or length(trim(p_abstract)) > 15000 then
    raise exception 'Başlık en fazla 500, abstract en fazla 15000 karakter olabilir.';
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

-- ---------------------------------------------------------------------
-- Yetkiler
-- ---------------------------------------------------------------------
revoke execute on function
  public.delete_article(uuid, text),
  public.get_article_reviews(uuid),
  public.set_article_journal(uuid, text, text, text, text, text),
  public.add_file(uuid, text, text, text),
  public.reviewer_decide(uuid, text, text),
  public.extend_review(uuid, int),
  public.assign_reviewers(uuid, uuid[], int),
  public.create_article(text, text, jsonb),
  public.update_article(uuid, text, text, jsonb, boolean)
from public, anon;

grant execute on function
  public.delete_article(uuid, text),
  public.get_article_reviews(uuid),
  public.set_article_journal(uuid, text, text, text, text, text),
  public.add_file(uuid, text, text, text),
  public.reviewer_decide(uuid, text, text),
  public.extend_review(uuid, int),
  public.assign_reviewers(uuid, uuid[], int),
  public.create_article(text, text, jsonb),
  public.update_article(uuid, text, text, jsonb, boolean)
to authenticated;

revoke execute on function
  private.assign_article_doc_code(),
  private.audit(text, text, text, text, jsonb),
  private.audit_user_roles(),
  private.audit_role_invites(),
  private.audit_publications(),
  private.audit_researchers()
from public, anon, authenticated;
