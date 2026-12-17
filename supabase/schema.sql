-- =====================================================================
-- Nöron Makale Takip Arayüzü — Supabase şeması
-- Supabase panelinde: SQL Editor → New query → bu dosyanın tamamını
-- yapıştır → Run. Tek seferde çalıştırılmak üzere yazılmıştır.
-- =====================================================================

-- Admin e-postası ve başlangıç rolleri bu dosyada DEĞİL, supabase/roles.local.sql
-- dosyasında tanımlanır (örnek: supabase/roles.example.sql). Bu dosyadan sonra çalıştır.

create schema if not exists private;

-- ---------------------------------------------------------------------
-- Tipler
-- ---------------------------------------------------------------------
do $$ begin
  create type public.app_role as enum
    ('admin', 'researcher', 'primary_editor', 'secondary_editor', 'reviewer');
exception when duplicate_object then null; end $$;

do $$ begin
  create type public.article_status as enum (
    'draft',                 -- PDF bekleniyor
    'editor1_review',        -- Birincil Editör onayı bekleniyor
    'editor2_review',        -- İkincil Editör onayı bekleniyor
    'editor_revision',       -- Editörden revizyon istendi (yazarda)
    'reviewer_assignment',   -- Hakem ataması bekleniyor
    'under_review',          -- Hakem değerlendirmesinde
    'reviewer_revision',     -- Hakemden revizyon istendi (yazarda)
    'submit_window',         -- 24 saatlik submit izni açık
    'submit_expired',        -- Submit izni süresi doldu
    'submit_declared',       -- Yazar gönderim bildirimi yaptı
    'submitted',             -- Submitlenmiştir (global)
    'journal_revision',      -- Dergiden revize geldi (yazarda)
    'journal_revision_done', -- Dergi revizyonu tamamlandı
    'journal_rejected',      -- Dergiden red geldi
    'rework',                -- Yeni dergi için düzenleniyor (yazarda)
    'accepted',              -- Kabul Edilmiştir
    'archived'               -- Arşivlendi
  );
exception when duplicate_object then null; end $$;

-- ---------------------------------------------------------------------
-- Tablolar
-- ---------------------------------------------------------------------
create table if not exists public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  email text not null,
  full_name text not null default '',
  created_at timestamptz not null default now()
);

create table if not exists public.user_roles (
  user_id uuid not null references public.profiles(id) on delete cascade,
  role public.app_role not null,
  created_at timestamptz not null default now(),
  primary key (user_id, role)
);

-- Henüz kayıt olmamış kişilere e-posta ile önceden rol atama
create table if not exists public.role_invites (
  email text not null,
  role public.app_role not null,
  created_at timestamptz not null default now(),
  primary key (email, role)
);

create table if not exists public.articles (
  id uuid primary key default gen_random_uuid(),
  title text not null,
  abstract text not null,
  owner_id uuid not null references public.profiles(id),
  status public.article_status not null default 'draft',
  round int not null default 1,
  review_days int not null default 7,
  review_deadline timestamptz,
  review_overdue_notified boolean not null default false,
  submit_deadline timestamptz,
  journal_name text,
  journal_deadline timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.article_authors (
  article_id uuid not null references public.articles(id) on delete cascade,
  position int not null check (position >= 1),
  user_id uuid references public.profiles(id),
  name text not null,
  primary key (article_id, position)
);

create table if not exists public.article_files (
  id uuid primary key default gen_random_uuid(),
  article_id uuid not null references public.articles(id) on delete cascade,
  kind text not null check (kind in
    ('manuscript', 'editor_note', 'reviewer_file', 'journal_file', 'response')),
  path text not null,
  file_name text not null,
  uploaded_by uuid not null references public.profiles(id),
  created_at timestamptz not null default now()
);

create table if not exists public.article_events (
  id bigint generated always as identity primary key,
  article_id uuid not null references public.articles(id) on delete cascade,
  actor_id uuid references public.profiles(id),
  action text not null,
  note text,
  created_at timestamptz not null default now()
);

create table if not exists public.reviewer_assignments (
  article_id uuid not null references public.articles(id) on delete cascade,
  reviewer_id uuid not null references public.profiles(id),
  decision text check (decision in ('approve', 'revision')),
  note text,
  decided_at timestamptz,
  assigned_at timestamptz not null default now(),
  primary key (article_id, reviewer_id)
);

create table if not exists public.submission_checklists (
  id bigint generated always as identity primary key,
  article_id uuid not null references public.articles(id) on delete cascade,
  user_id uuid not null references public.profiles(id),
  items jsonb not null,
  journal_name text,
  created_at timestamptz not null default now()
);

create table if not exists public.notifications (
  id bigint generated always as identity primary key,
  user_id uuid not null references public.profiles(id) on delete cascade,
  article_id uuid references public.articles(id) on delete cascade,
  message text not null,
  is_read boolean not null default false,
  created_at timestamptz not null default now()
);

create index if not exists notifications_user_idx on public.notifications (user_id, is_read);
create index if not exists events_article_idx on public.article_events (article_id);
create index if not exists files_article_idx on public.article_files (article_id);

-- ---------------------------------------------------------------------
-- Yardımcı fonksiyonlar (RLS içinde kullanılır)
-- ---------------------------------------------------------------------
create or replace function private.admin_email() returns text
language sql stable as $$ select 'admin@example.com'::text $$;  -- roles.local.sql ile değiştirilir

create or replace function public.has_role(r public.app_role) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.user_roles where user_id = auth.uid() and role = r)
$$;

create or replace function public.is_editor() returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.user_roles
                 where user_id = auth.uid()
                   and role in ('primary_editor', 'secondary_editor', 'admin'))
$$;

create or replace function public.is_article_author(aid uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.articles where id = aid and owner_id = auth.uid())
      or exists (select 1 from public.article_authors where article_id = aid and user_id = auth.uid())
$$;

create or replace function public.is_article_reviewer(aid uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.reviewer_assignments
                 where article_id = aid and reviewer_id = auth.uid())
$$;

create or replace function public.can_view_article(aid uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select public.is_editor() or public.is_article_author(aid) or public.is_article_reviewer(aid)
$$;

-- ---------------------------------------------------------------------
-- İç yardımcılar (private şeması API'ye açık değildir)
-- ---------------------------------------------------------------------
create or replace function private.author_ids(aid uuid) returns uuid[]
language sql stable security definer set search_path = public as $$
  select array(
    select owner_id from public.articles where id = aid
    union
    select user_id from public.article_authors where article_id = aid and user_id is not null)
$$;

create or replace function private.role_ids(roles public.app_role[]) returns uuid[]
language sql stable security definer set search_path = public as $$
  select array(select distinct user_id from public.user_roles where role = any(roles))
$$;

create or replace function private.notify(uids uuid[], aid uuid, msg text) returns void
language sql security definer set search_path = public as $$
  insert into public.notifications (user_id, article_id, message)
  select distinct u, aid, msg from unnest(uids) as u
  where u is not null and u is distinct from auth.uid()
$$;

create or replace function private.log(aid uuid, act text, note text default null) returns void
language sql security definer set search_path = public as $$
  insert into public.article_events (article_id, actor_id, action, note)
  values (aid, auth.uid(), act, nullif(trim(coalesce(note, '')), ''))
$$;

create or replace function private.title_of(aid uuid) returns text
language sql stable security definer set search_path = public as $$
  select '"' || title || '"' from public.articles where id = aid
$$;

create or replace function private.get_article(aid uuid) returns public.articles
language plpgsql security definer set search_path = public as $$
declare a public.articles;
begin
  select * into a from public.articles where id = aid for update;
  if not found then raise exception 'Makale bulunamadı.'; end if;
  return a;
end $$;

create or replace function private.open_submit_window(aid uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  update public.articles
     set status = 'submit_window', submit_deadline = now() + interval '24 hours', updated_at = now()
   where id = aid;
  perform private.log(aid, 'Submit izni açıldı (24 saat)');
  perform private.notify(private.author_ids(aid), aid,
    private.title_of(aid) || ' için 24 saatlik submit izni açıldı. Kontrol listesini onaylayarak gönderim bildirimini yapın.');
end $$;

-- Hakem sonuçlarını değerlendirir
create or replace function private.evaluate_review(aid uuid) returns void
language plpgsql security definer set search_path = public as $$
declare
  a public.articles;
  n_approve int; n_revision int; n_pending int;
begin
  select * into a from public.articles where id = aid;
  if a.status <> 'under_review' then return; end if;

  select count(*) filter (where decision = 'approve'),
         count(*) filter (where decision = 'revision'),
         count(*) filter (where decision is null)
    into n_approve, n_revision, n_pending
    from public.reviewer_assignments where article_id = aid;

  if n_approve >= 3 then
    perform private.log(aid, '3 hakem onayladı');
    perform private.open_submit_window(aid);
  elsif n_pending = 0 or now() > a.review_deadline then
    if n_revision > 0 then
      update public.articles set status = 'reviewer_revision', updated_at = now() where id = aid;
      perform private.log(aid, 'Hakemlerden revizyon talebi geldi');
      perform private.notify(private.author_ids(aid), aid,
        private.title_of(aid) || ' için hakemlerden revizyon talebi geldi.');
    elsif n_approve >= 2 and now() > a.review_deadline then
      perform private.log(aid, 'Süre doldu, 2 hakem onayı yeterli görüldü');
      perform private.open_submit_window(aid);
    elsif now() > a.review_deadline and not a.review_overdue_notified then
      update public.articles set review_overdue_notified = true where id = aid;
      perform private.log(aid, 'Hakem süresi doldu, yeterli onay yok');
      perform private.notify(private.role_ids(array['primary_editor','secondary_editor']::public.app_role[]), aid,
        private.title_of(aid) || ' için hakem süresi doldu ancak yeterli onay yok. Süreyi uzatabilirsiniz.');
    end if;
  end if;
end $$;

-- ---------------------------------------------------------------------
-- Yeni kullanıcı tetikleyicisi
-- ---------------------------------------------------------------------
create or replace function private.handle_new_user() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  insert into public.profiles (id, email, full_name)
  values (new.id, lower(new.email), coalesce(new.raw_user_meta_data->>'full_name', ''));

  insert into public.user_roles (user_id, role) values (new.id, 'researcher');

  insert into public.user_roles (user_id, role)
  select new.id, role from public.role_invites where email = lower(new.email)
  on conflict do nothing;
  delete from public.role_invites where email = lower(new.email);

  if lower(new.email) = private.admin_email() then
    insert into public.user_roles (user_id, role) values (new.id, 'admin') on conflict do nothing;
  end if;
  return new;
end $$;

drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created
  after insert on auth.users
  for each row execute function private.handle_new_user();

-- ---------------------------------------------------------------------
-- RLS
-- ---------------------------------------------------------------------
alter table public.profiles enable row level security;
alter table public.user_roles enable row level security;
alter table public.role_invites enable row level security;
alter table public.articles enable row level security;
alter table public.article_authors enable row level security;
alter table public.article_files enable row level security;
alter table public.article_events enable row level security;
alter table public.reviewer_assignments enable row level security;
alter table public.submission_checklists enable row level security;
alter table public.notifications enable row level security;

drop policy if exists "profiles read" on public.profiles;
create policy "profiles read" on public.profiles for select to authenticated using (true);
drop policy if exists "profiles update own" on public.profiles;
create policy "profiles update own" on public.profiles for update to authenticated
  using (id = auth.uid()) with check (id = auth.uid());

drop policy if exists "roles read" on public.user_roles;
create policy "roles read" on public.user_roles for select to authenticated using (true);
drop policy if exists "roles admin insert" on public.user_roles;
create policy "roles admin insert" on public.user_roles for insert to authenticated
  with check (public.has_role('admin'));
drop policy if exists "roles admin delete" on public.user_roles;
create policy "roles admin delete" on public.user_roles for delete to authenticated
  using (public.has_role('admin') and not (user_id = auth.uid() and role = 'admin') and role <> 'researcher');

drop policy if exists "invites admin" on public.role_invites;
create policy "invites admin" on public.role_invites for all to authenticated
  using (public.has_role('admin')) with check (public.has_role('admin'));

drop policy if exists "articles read" on public.articles;
create policy "articles read" on public.articles for select to authenticated
  using (public.can_view_article(id));

drop policy if exists "authors read" on public.article_authors;
create policy "authors read" on public.article_authors for select to authenticated
  using (public.can_view_article(article_id));

drop policy if exists "files read" on public.article_files;
create policy "files read" on public.article_files for select to authenticated
  using (public.can_view_article(article_id));

drop policy if exists "events read" on public.article_events;
create policy "events read" on public.article_events for select to authenticated
  using (public.can_view_article(article_id));

-- Hakemler birbirinin kararını görmez; yazar ve editörler hepsini görür
drop policy if exists "assignments read" on public.reviewer_assignments;
create policy "assignments read" on public.reviewer_assignments for select to authenticated
  using (reviewer_id = auth.uid() or public.is_editor() or public.is_article_author(article_id));

drop policy if exists "checklists read" on public.submission_checklists;
create policy "checklists read" on public.submission_checklists for select to authenticated
  using (public.can_view_article(article_id));

drop policy if exists "notifications own" on public.notifications;
create policy "notifications own" on public.notifications for select to authenticated
  using (user_id = auth.uid());
drop policy if exists "notifications mark read" on public.notifications;
create policy "notifications mark read" on public.notifications for update to authenticated
  using (user_id = auth.uid()) with check (user_id = auth.uid());

-- ---------------------------------------------------------------------
-- Dosya depolama (özel bucket, makale klasörü: <makale_id>/<dosya>)
-- ---------------------------------------------------------------------
insert into storage.buckets (id, name, public, file_size_limit)
values ('articles', 'articles', false, 52428800)
on conflict (id) do nothing;

drop policy if exists "article files read" on storage.objects;
create policy "article files read" on storage.objects for select to authenticated
  using (bucket_id = 'articles'
         and public.can_view_article(((storage.foldername(name))[1])::uuid));

drop policy if exists "article files upload" on storage.objects;
create policy "article files upload" on storage.objects for insert to authenticated
  with check (bucket_id = 'articles'
              and public.can_view_article(((storage.foldername(name))[1])::uuid));

-- =====================================================================
-- İŞ AKIŞI FONKSİYONLARI (uygulama bunları çağırır)
-- =====================================================================

-- Yeni makale (taslak). PDF yüklendikten sonra author_submit çağrılır.
create or replace function public.create_article(p_title text, p_abstract text, p_authors jsonb)
returns uuid language plpgsql security definer set search_path = public as $$
declare aid uuid; au jsonb;
begin
  if auth.uid() is null then raise exception 'Giriş yapmalısınız.'; end if;
  if coalesce(trim(p_title), '') = '' or coalesce(trim(p_abstract), '') = '' then
    raise exception 'Başlık ve abstract zorunludur.';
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

-- Dosya kaydı (dosya önce storage'a yüklenir)
create or replace function public.add_file(p_article uuid, p_kind text, p_path text, p_name text)
returns uuid language plpgsql security definer set search_path = public as $$
declare fid uuid;
begin
  if split_part(p_path, '/', 1) <> p_article::text then raise exception 'Geçersiz dosya yolu.'; end if;
  if p_kind in ('manuscript', 'response') and not public.is_article_author(p_article) then
    raise exception 'Bu dosyayı yalnızca yazarlar yükleyebilir.';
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

-- Yazar: makaleyi (yeniden) gönderir
create or replace function public.author_submit(p_article uuid, p_note text default null)
returns void language plpgsql security definer set search_path = public as $$
declare a public.articles;
begin
  a := private.get_article(p_article);
  if not public.is_article_author(p_article) then raise exception 'Yalnızca yazarlar gönderebilir.'; end if;
  if not exists (select 1 from public.article_files where article_id = p_article and kind = 'manuscript') then
    raise exception 'Önce derlenmiş PDF yüklenmelidir.';
  end if;

  if a.status in ('draft', 'editor_revision') then
    update public.articles set status = 'editor1_review', updated_at = now() where id = p_article;
    perform private.log(p_article,
      case when a.status = 'draft' then 'Birincil Editöre gönderildi' else 'Revizyon sonrası Birincil Editöre gönderildi' end,
      p_note);
    perform private.notify(private.role_ids(array['primary_editor']::public.app_role[]), p_article,
      private.title_of(p_article) || ' Birincil Editör onayınızı bekliyor.');

  elsif a.status = 'reviewer_revision' then
    update public.reviewer_assignments
       set decision = null, note = null, decided_at = null
     where article_id = p_article;
    update public.articles
       set status = 'under_review', round = round + 1, review_overdue_notified = false,
           review_deadline = now() + make_interval(days => review_days), updated_at = now()
     where id = p_article;
    perform private.log(p_article, 'Hakem revizyonu sonrası hakemlere yeniden gönderildi', p_note);
    perform private.notify(array(select reviewer_id from public.reviewer_assignments where article_id = p_article),
      p_article, private.title_of(p_article) || ' revize edildi, yeniden değerlendirmeniz bekleniyor.');

  elsif a.status = 'rework' then
    perform private.log(p_article, 'Yeni dergi için düzenleme tamamlandı', p_note);
    perform private.open_submit_window(p_article);

  elsif a.status = 'journal_revision' then
    update public.articles set status = 'journal_revision_done', updated_at = now() where id = p_article;
    perform private.log(p_article, 'Dergi revizyonu tamamlandı', p_note);
    perform private.notify(private.role_ids(array['primary_editor','secondary_editor']::public.app_role[]),
      p_article, private.title_of(p_article) || ' için dergi revizyonu tamamlandı.');
  else
    raise exception 'Makale bu aşamada gönderilemez.';
  end if;
end $$;

-- Editör onayı / revizyon (Birincil → İkincil)
create or replace function public.editor_decide(p_article uuid, p_approve boolean, p_note text default null)
returns void language plpgsql security definer set search_path = public as $$
declare a public.articles; stage text;
begin
  a := private.get_article(p_article);
  if public.is_article_author(p_article) then raise exception 'Kendi makalenizde editör olarak işlem yapamazsınız.'; end if;

  if a.status = 'editor1_review' then
    if not public.has_role('primary_editor') then raise exception 'Bu aşama Birincil Editör yetkisi gerektirir.'; end if;
    stage := 'Birincil Editör';
  elsif a.status = 'editor2_review' then
    if not public.has_role('secondary_editor') then raise exception 'Bu aşama İkincil Editör yetkisi gerektirir.'; end if;
    stage := 'İkincil Editör';
  else
    raise exception 'Makale editör onayı aşamasında değil.';
  end if;

  if not p_approve then
    if coalesce(trim(p_note), '') = '' then raise exception 'Revizyon notu zorunludur.'; end if;
    update public.articles set status = 'editor_revision', updated_at = now() where id = p_article;
    perform private.log(p_article, stage || ' revizyon istedi', p_note);
    perform private.notify(private.author_ids(p_article), p_article,
      private.title_of(p_article) || ' için ' || stage || ' revizyon istedi.');
  elsif a.status = 'editor1_review' then
    update public.articles set status = 'editor2_review', updated_at = now() where id = p_article;
    perform private.log(p_article, 'Birincil Editör onayladı', p_note);
    perform private.notify(private.role_ids(array['secondary_editor']::public.app_role[]), p_article,
      private.title_of(p_article) || ' İkincil Editör onayınızı bekliyor.');
  else
    update public.articles set status = 'reviewer_assignment', updated_at = now() where id = p_article;
    perform private.log(p_article, 'İkincil Editör onayladı', p_note);
    perform private.notify(private.role_ids(array['primary_editor','secondary_editor']::public.app_role[]),
      p_article, private.title_of(p_article) || ' iki editörden de onay aldı, hakem ataması bekleniyor.');
  end if;
end $$;

-- 3 hakem ata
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
  if p_days is null or p_days < 1 then raise exception 'Değerlendirme süresi en az 1 gün olmalıdır.'; end if;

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

-- Editör: hakem süresini uzat
create or replace function public.extend_review(p_article uuid, p_days int)
returns void language plpgsql security definer set search_path = public as $$
declare a public.articles;
begin
  a := private.get_article(p_article);
  if not (public.has_role('primary_editor') or public.has_role('secondary_editor')) then
    raise exception 'Yalnızca editörler süre uzatabilir.';
  end if;
  if a.status <> 'under_review' then raise exception 'Makale hakem değerlendirmesinde değil.'; end if;
  update public.articles
     set review_deadline = greatest(review_deadline, now()) + make_interval(days => p_days),
         review_overdue_notified = false, updated_at = now()
   where id = p_article;
  perform private.log(p_article, 'Hakem süresi ' || p_days || ' gün uzatıldı');
  perform private.notify(array(select reviewer_id from public.reviewer_assignments
                               where article_id = p_article and decision is null),
    p_article, private.title_of(p_article) || ' için değerlendirme süreniz ' || p_days || ' gün uzatıldı.');
end $$;

-- Hakem kararı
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

  perform private.log(p_article,
    case when p_decision = 'approve' then 'Bir hakem onayladı' else 'Bir hakem revizyon istedi' end);
  perform private.notify(private.role_ids(array['primary_editor','secondary_editor']::public.app_role[]),
    p_article, private.title_of(p_article) || ': bir hakem değerlendirmesini tamamladı.');
  perform private.evaluate_review(p_article);
end $$;

-- Süre kontrolü (uygulama açıldıkça çağrılır)
create or replace function public.check_deadlines()
returns void language plpgsql security definer set search_path = public as $$
declare r record;
begin
  for r in select id from public.articles
           where status = 'under_review' and review_deadline < now() and not review_overdue_notified
  loop
    perform private.evaluate_review(r.id);
  end loop;

  for r in select id from public.articles where status = 'submit_window' and submit_deadline < now()
  loop
    update public.articles set status = 'submit_expired', updated_at = now() where id = r.id;
    perform private.log(r.id, '24 saatlik submit izni süresi doldu');
    perform private.notify(private.author_ids(r.id) || private.role_ids(array['primary_editor']::public.app_role[]),
      r.id, private.title_of(r.id) || ' için submit izni süresi doldu.');
  end loop;
end $$;

-- Yazar: 5 maddelik kontrol listesiyle gönderim bildirimi
create or replace function public.declare_submission(p_article uuid, p_items jsonb, p_journal text)
returns void language plpgsql security definer set search_path = public as $$
declare a public.articles; k text;
begin
  a := private.get_article(p_article);
  if not public.is_article_author(p_article) then raise exception 'Yalnızca yazarlar gönderim bildirimi yapabilir.'; end if;
  if a.status <> 'submit_window' then raise exception 'Submit izni açık değil.'; end if;
  if a.submit_deadline < now() then raise exception '24 saatlik submit izni süresi doldu.'; end if;
  foreach k in array array['compiled','author_order','corresponding','journal_format','references'] loop
    if coalesce((p_items->>k)::boolean, false) is not true then
      raise exception 'Kontrol listesindeki tüm maddeler onaylanmalıdır.';
    end if;
  end loop;
  if coalesce(trim(p_journal), '') = '' then raise exception 'Hedef dergi adı zorunludur.'; end if;

  insert into public.submission_checklists (article_id, user_id, items, journal_name)
  values (p_article, auth.uid(), p_items, trim(p_journal));
  update public.articles set status = 'submit_declared', journal_name = trim(p_journal), updated_at = now()
   where id = p_article;
  perform private.log(p_article, 'Yazar gönderim bildirimi yaptı (' || trim(p_journal) || ')');
  perform private.notify(private.role_ids(array['primary_editor','secondary_editor']::public.app_role[]),
    p_article, private.title_of(p_article) || ' için yazar gönderim bildirimi yaptı: ' || trim(p_journal));
end $$;

-- Birincil Editör: süresi dolan submit iznini yeniden aç
create or replace function public.reopen_submit_window(p_article uuid)
returns void language plpgsql security definer set search_path = public as $$
declare a public.articles;
begin
  a := private.get_article(p_article);
  if not public.has_role('primary_editor') then raise exception 'Bu işlem Birincil Editör yetkisi gerektirir.'; end if;
  if a.status <> 'submit_expired' then raise exception 'Submit izni süresi dolmuş değil.'; end if;
  perform private.open_submit_window(p_article);
end $$;

-- Birincil Editör: global durumlar (Submitlenmiştir / Kabul Edilmiştir)
create or replace function public.set_global_status(p_article uuid, p_status text, p_journal text default null)
returns void language plpgsql security definer set search_path = public as $$
declare a public.articles;
begin
  a := private.get_article(p_article);
  if not public.has_role('primary_editor') then
    raise exception 'Global durumu yalnızca Birincil Editör değiştirebilir.';
  end if;

  if p_status = 'submitted' then
    if a.status not in ('submit_declared', 'journal_revision_done') then
      raise exception 'Makale bu aşamada Submitlenmiştir yapılamaz.';
    end if;
    update public.articles
       set status = 'submitted', journal_name = coalesce(nullif(trim(p_journal), ''), journal_name),
           journal_deadline = null, updated_at = now()
     where id = p_article;
    perform private.log(p_article, 'Durum: Submitlenmiştir');
    perform private.notify(private.author_ids(p_article) || private.role_ids(array['secondary_editor']::public.app_role[]),
      p_article, private.title_of(p_article) || ' dergiye submitlenmiştir.');
  elsif p_status = 'accepted' then
    if a.status <> 'submitted' then raise exception 'Yalnızca submitlenmiş makale kabul edilebilir.'; end if;
    update public.articles set status = 'accepted', updated_at = now() where id = p_article;
    perform private.log(p_article, 'Durum: Kabul Edilmiştir');
    perform private.notify(private.author_ids(p_article) || private.role_ids(array['secondary_editor']::public.app_role[]),
      p_article, 'Tebrikler! ' || private.title_of(p_article) || ' dergi tarafından kabul edilmiştir.');
  else
    raise exception 'Geçersiz durum.';
  end if;
end $$;

-- Editörler: dergiden revize / red
create or replace function public.journal_response(p_article uuid, p_kind text, p_note text, p_deadline timestamptz default null)
returns void language plpgsql security definer set search_path = public as $$
declare a public.articles;
begin
  a := private.get_article(p_article);
  if not (public.has_role('primary_editor') or public.has_role('secondary_editor')) then
    raise exception 'Bu işlemi editörler yapabilir.';
  end if;
  if a.status <> 'submitted' then raise exception 'Makale submitlenmiş durumda değil.'; end if;

  if p_kind = 'revision' then
    if p_deadline is null or p_deadline < now() then raise exception 'Geçerli bir revizyon son tarihi girilmelidir.'; end if;
    update public.articles set status = 'journal_revision', journal_deadline = p_deadline, updated_at = now()
     where id = p_article;
    perform private.log(p_article, 'Dergiden revize geldi (son tarih: ' || to_char(p_deadline at time zone 'Europe/Istanbul', 'DD.MM.YYYY HH24:MI') || ')', p_note);
    perform private.notify(private.author_ids(p_article), p_article,
      private.title_of(p_article) || ' için dergiden revize geldi. Hakem dosyalarını ve son tarihi kontrol edin.');
  elsif p_kind = 'rejected' then
    update public.articles set status = 'journal_rejected', updated_at = now() where id = p_article;
    perform private.log(p_article, 'Dergiden red geldi', p_note);
    perform private.notify(private.author_ids(p_article), p_article,
      private.title_of(p_article) || ' için dergiden red geldi.');
  else
    raise exception 'Geçersiz işlem.';
  end if;
end $$;

-- Editörler: red sonrası yeni dergi için düzenleme veya arşiv
create or replace function public.after_rejection(p_article uuid, p_action text, p_note text default null)
returns void language plpgsql security definer set search_path = public as $$
declare a public.articles;
begin
  a := private.get_article(p_article);
  if not (public.has_role('primary_editor') or public.has_role('secondary_editor')) then
    raise exception 'Bu işlemi editörler yapabilir.';
  end if;
  if a.status <> 'journal_rejected' then raise exception 'Makale red durumunda değil.'; end if;

  if p_action = 'rework' then
    update public.articles set status = 'rework', journal_name = null, updated_at = now() where id = p_article;
    perform private.log(p_article, 'Yeni dergi için düzenleme istendi', p_note);
    perform private.notify(private.author_ids(p_article), p_article,
      private.title_of(p_article) || ' yeni bir dergi için düzenlenecek. Notları kontrol edin.');
  elsif p_action = 'archive' then
    update public.articles set status = 'archived', updated_at = now() where id = p_article;
    perform private.log(p_article, 'Makale arşivlendi', p_note);
    perform private.notify(private.author_ids(p_article), p_article, private.title_of(p_article) || ' arşivlendi.');
  else
    raise exception 'Geçersiz işlem.';
  end if;
end $$;

-- Editörler: dosya/not paylaşımı (herhangi bir aşamada yazara not iletmek için)
create or replace function public.editor_share(p_article uuid, p_note text)
returns void language plpgsql security definer set search_path = public as $$
begin
  perform private.get_article(p_article);
  if not (public.has_role('primary_editor') or public.has_role('secondary_editor')) then
    raise exception 'Bu işlemi editörler yapabilir.';
  end if;
  perform private.log(p_article, 'Editör dosya/not paylaştı', p_note);
  perform private.notify(private.author_ids(p_article), p_article,
    private.title_of(p_article) || ' için editörden yeni dosya/not paylaşıldı.');
end $$;

-- ---------------------------------------------------------------------
-- Yetkiler: iç fonksiyonlar dışarıya kapalı, anonim kullanıcı hiçbir şey çalıştıramaz
-- ---------------------------------------------------------------------
revoke all on schema private from public, anon, authenticated;
revoke execute on all functions in schema private from public, anon, authenticated;

revoke execute on function
  public.create_article(text, text, jsonb),
  public.add_file(uuid, text, text, text),
  public.author_submit(uuid, text),
  public.editor_decide(uuid, boolean, text),
  public.assign_reviewers(uuid, uuid[], int),
  public.extend_review(uuid, int),
  public.reviewer_decide(uuid, text, text),
  public.check_deadlines(),
  public.declare_submission(uuid, jsonb, text),
  public.reopen_submit_window(uuid),
  public.set_global_status(uuid, text, text),
  public.journal_response(uuid, text, text, timestamptz),
  public.after_rejection(uuid, text, text),
  public.editor_share(uuid, text)
from public, anon;

grant execute on function
  public.create_article(text, text, jsonb),
  public.add_file(uuid, text, text, text),
  public.author_submit(uuid, text),
  public.editor_decide(uuid, boolean, text),
  public.assign_reviewers(uuid, uuid[], int),
  public.extend_review(uuid, int),
  public.reviewer_decide(uuid, text, text),
  public.check_deadlines(),
  public.declare_submission(uuid, jsonb, text),
  public.reopen_submit_window(uuid),
  public.set_global_status(uuid, text, text),
  public.journal_response(uuid, text, text, timestamptz),
  public.after_rejection(uuid, text, text),
  public.editor_share(uuid, text)
to authenticated;

-- Doğrudan tablo yazımı kapalı; tüm değişiklikler yukarıdaki fonksiyonlarla yapılır
revoke insert, update, delete on public.articles, public.article_authors, public.article_files,
  public.article_events, public.reviewer_assignments, public.submission_checklists
from anon, authenticated;
revoke insert, update, delete on public.notifications from anon, authenticated;
grant update (is_read) on public.notifications to authenticated;
revoke insert, update, delete on public.profiles from anon, authenticated;
grant update (full_name) on public.profiles to authenticated;
revoke all on all tables in schema public from anon;

-- Kayıt tetikleyicisinin çalışabilmesi için
grant usage on schema private to supabase_auth_admin;
grant execute on function private.handle_new_user() to supabase_auth_admin;

-- E-posta değişiminde profil ve rolleri güncelle
create or replace function private.handle_user_email_change() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  update public.profiles set email = lower(new.email) where id = new.id;

  insert into public.user_roles (user_id, role)
  select new.id, role from public.role_invites where email = lower(new.email)
  on conflict do nothing;
  delete from public.role_invites where email = lower(new.email);

  if lower(new.email) = private.admin_email() then
    insert into public.user_roles (user_id, role) values (new.id, 'admin') on conflict do nothing;
  end if;
  return new;
end $$;

drop trigger if exists on_auth_user_email_changed on auth.users;
create trigger on_auth_user_email_changed
  after update of email on auth.users
  for each row when (old.email is distinct from new.email)
  execute function private.handle_user_email_change();

revoke execute on function private.handle_user_email_change() from public, anon, authenticated;
grant execute on function private.handle_user_email_change() to supabase_auth_admin;

-- Başlangıç rolleri: supabase/roles.local.sql (örnek: supabase/roles.example.sql)
